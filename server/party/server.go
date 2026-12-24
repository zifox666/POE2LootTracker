package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"math"
	"net"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/coder/websocket"
)

const (
	// No 0/O or 1/I, so a code can be read out loud.
	codeAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
	codeLength   = 6

	maxMembers    = 6
	maxParties    = 5000
	maxNameRunes  = 24
	maxRuns       = 8
	maxItems      = 1000
	maxPickups    = 20
	maxText       = 300
	maxMessage    = 512 << 10
	memberTimeout = 30 * time.Minute

	joinTimeout  = 10 * time.Second
	writeTimeout = 10 * time.Second
	// Shorter than the idle limits of the reverse proxy (60 s) and Cloudflare (100 s).
	pingInterval = 20 * time.Second

	// Per client address. Unknown codes are what guessing looks like, so they get the smaller one.
	connectsPerMinute = 60
	missesPerMinute   = 15
	// Per connection: a client sends at most a few updates a second.
	messagesPerMinute = 600
)

type item struct {
	Key   string `json:"key"`
	Count int64  `json:"count"`
}

// run is one map of a member. The server only passes it on; the clients match maps by hash.
type run struct {
	ID       string  `json:"id"`
	Hash     string  `json:"hash"`
	CostName string  `json:"costName"`
	CostEx   float64 `json:"costEx"`
	Kills    [4]int  `json:"kills"`
	ItemsRev string  `json:"itemsRev"`
	// Items is left out when the receiver already has ItemsRev, in both directions.
	Items *[]item `json:"items,omitempty"`
}

type pickup struct {
	Seq   int64  `json:"seq"`
	Hash  string `json:"hash"`
	Key   string `json:"key"`
	Count int64  `json:"count"`
}

// clientMessage is everything a client sends: "create" or "join" first, then "state" whenever its
// numbers change, and "leave" at the end.
type clientMessage struct {
	Op   string `json:"op"`
	Code string `json:"code"`
	// Key is the member's secret. Other members only ever see the id derived from it.
	Key string `json:"key"`
	// Rejoin is set by a client that was already in this party: the party is recreated under the
	// same code if the server has restarted or dropped it in the meantime. Host restores its role.
	Rejoin  bool     `json:"rejoin"`
	Host    bool     `json:"host"`
	Name    string   `json:"name"`
	Runs    []run    `json:"runs"`
	Pickups []pickup `json:"pickups"`
}

type memberView struct {
	ID      string   `json:"id"`
	Name    string   `json:"name"`
	Online  bool     `json:"online"`
	Host    bool     `json:"host"`
	Runs    []run    `json:"runs"`
	Pickups []pickup `json:"pickups"`
}

type partyView struct {
	Code    string       `json:"code"`
	Self    string       `json:"self"`
	Members []memberView `json:"members"`
}

type member struct {
	id       string
	name     string
	order    int
	lastSeen time.Time
	conn     *connection // nil while offline
	runs     []run
	pickups  []pickup
}

type party struct {
	code    string
	members map[string]*member // by public id
	joins   int
}

type connection struct {
	socket *websocket.Conn
	party  *party
	member *member
	// changed holds at most one signal: updates that arrive while one is being sent are combined.
	changed chan struct{}
	// known maps "member/run" to the item revision this client already received.
	known map[string]string
}

type window struct {
	start            time.Time
	connects, misses int
}

type server struct {
	mu      sync.Mutex
	parties map[string]*party
	clients map[string]*window
	now     func() time.Time
}

type partyError string

func (e partyError) Error() string { return string(e) }

const (
	errBadRequest  = partyError("bad_request")
	errNotFound    = partyError("party_not_found")
	errFull        = partyError("party_full")
	errRateLimited = partyError("rate_limited")
	errBusy        = partyError("server_full")
)

func newServer() *server {
	return &server{parties: map[string]*party{}, clients: map[string]*window{}, now: time.Now}
}

func (s *server) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("ok\n")) })
	mux.HandleFunc("GET /v2/party", s.serve)
	return mux
}

func (s *server) serve(w http.ResponseWriter, r *http.Request) {
	socket, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer socket.CloseNow()
	socket.SetReadLimit(maxMessage)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	c, err := s.enter(ctx, socket, clientAddress(r))
	if err != nil {
		if code, ok := err.(partyError); ok {
			_ = send(ctx, socket, map[string]string{"error": string(code)})
			_ = socket.Close(websocket.StatusPolicyViolation, string(code))
		}
		return
	}
	defer s.disconnect(c)
	go func() {
		defer cancel()
		s.push(ctx, c)
	}()

	windowStart, messages := s.now(), 0
	for {
		var message clientMessage
		if receive(ctx, socket, &message) != nil {
			return
		}
		if now := s.now(); now.Sub(windowStart) > time.Minute {
			windowStart, messages = now, 0
		}
		if messages++; messages > messagesPerMinute || !message.valid() {
			return
		}
		switch message.Op {
		case "state":
			s.update(c, &message)
		case "leave":
			s.leave(c)
			_ = socket.Close(websocket.StatusNormalClosure, "")
			return
		}
	}
}

// enter waits for the first message and puts the client into its party.
func (s *server) enter(ctx context.Context, socket *websocket.Conn, client string) (*connection, error) {
	if !s.allow(client) {
		return nil, errRateLimited
	}
	ctx, cancel := context.WithTimeout(ctx, joinTimeout)
	defer cancel()
	var message clientMessage
	if err := receive(ctx, socket, &message); err != nil {
		return nil, err
	}
	if !message.valid() || len(message.Key) < 16 || len(message.Key) > 128 {
		return nil, errBadRequest
	}

	s.mu.Lock()
	defer s.mu.Unlock()
	var p *party
	switch message.Op {
	case "create":
		if len(s.parties) >= maxParties {
			return nil, errBusy
		}
		code := newCode()
		for s.parties[code] != nil {
			code = newCode()
		}
		p = &party{code: code, members: map[string]*member{}}
	case "join":
		code := strings.ToUpper(strings.TrimSpace(message.Code))
		p = s.parties[code]
		if p == nil {
			if !message.Rejoin || !validCode(code) {
				if w := s.clients[client]; w != nil {
					w.misses++
				}
				return nil, errNotFound
			}
			if len(s.parties) >= maxParties {
				return nil, errBusy
			}
			p = &party{code: code, members: map[string]*member{}}
		}
	default:
		return nil, errBadRequest
	}

	id := publicID(message.Key)
	self := p.members[id]
	if self == nil {
		p.dropExpired(s.now())
		if len(p.members) >= maxMembers {
			return nil, errFull
		}
		p.joins++
		self = &member{id: id, order: p.joins}
		if message.Rejoin && message.Host {
			self.order = 0
		}
		p.members[id] = self
	}
	s.parties[p.code] = p
	c := &connection{socket: socket, party: p, member: self, changed: make(chan struct{}, 1), known: map[string]string{}}
	if self.conn != nil {
		// The client reconnected before its old connection was noticed to be dead.
		go self.conn.socket.CloseNow()
	}
	self.conn = c
	self.apply(&message, s.now())
	p.notify(nil)
	return c, nil
}

func (s *server) update(c *connection, message *clientMessage) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.member.conn == c {
		c.member.apply(message, s.now())
		c.party.notify(c)
	}
}

func (s *server) leave(c *connection) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.member.conn != c {
		return
	}
	c.member.conn = nil
	delete(c.party.members, c.member.id)
	s.dropEmpty(c.party)
	c.party.notify(nil)
}

func (s *server) disconnect(c *connection) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if c.member.conn == c {
		c.member.conn = nil
		c.member.lastSeen = s.now()
		c.party.notify(nil)
	}
}

// push sends the party to one client whenever it changed.
func (s *server) push(ctx context.Context, c *connection) {
	ping := time.NewTicker(pingInterval)
	defer ping.Stop()
	for {
		var err error
		select {
		case <-ctx.Done():
			return
		case <-ping.C:
			pingCtx, cancel := context.WithTimeout(ctx, writeTimeout)
			err = c.socket.Ping(pingCtx)
			cancel()
		case <-c.changed:
			err = send(ctx, c.socket, s.view(c))
		}
		if err != nil {
			return
		}
	}
}

func (s *server) view(c *connection) *partyView {
	s.mu.Lock()
	defer s.mu.Unlock()
	ordered := make([]*member, 0, len(c.party.members))
	for _, m := range c.party.members {
		ordered = append(ordered, m)
	}
	sort.Slice(ordered, func(i, j int) bool {
		if ordered[i].order != ordered[j].order {
			return ordered[i].order < ordered[j].order
		}
		return ordered[i].id < ordered[j].id
	})
	view := &partyView{Code: c.party.code, Self: c.member.id}
	known := map[string]string{}
	for index, m := range ordered {
		next := memberView{ID: m.id, Name: m.name, Online: m.conn != nil, Host: index == 0, Runs: []run{}, Pickups: []pickup{}}
		// A client knows its own numbers better than the server does.
		if m != c.member {
			next.Pickups = m.pickups
			for _, r := range m.runs {
				key := m.id + "/" + r.ID
				if revision, ok := c.known[key]; ok && revision == r.ItemsRev {
					r.Items = nil
				}
				known[key] = r.ItemsRev
				next.Runs = append(next.Runs, r)
			}
		}
		view.Members = append(view.Members, next)
	}
	c.known = known
	return view
}

// apply stores what a member sent. Slices are replaced, never modified, so views stay valid.
func (m *member) apply(message *clientMessage, now time.Time) {
	m.name = message.Name
	m.lastSeen = now
	runs := make([]run, 0, len(message.Runs))
	for _, r := range message.Runs {
		if r.Items == nil {
			for _, old := range m.runs {
				if old.ID == r.ID && old.ItemsRev == r.ItemsRev {
					r.Items = old.Items
				}
			}
			if r.Items == nil {
				continue // items this server never received: nothing to pass on
			}
		}
		runs = append(runs, r)
	}
	m.runs = runs
	m.pickups = append([]pickup{}, message.Pickups...)
}

// notify wakes everyone except one connection. The caller holds the lock.
func (p *party) notify(except *connection) {
	for _, m := range p.members {
		if m.conn != nil && m.conn != except {
			select {
			case m.conn.changed <- struct{}{}:
			default:
			}
		}
	}
}

func (p *party) dropExpired(now time.Time) bool {
	dropped := false
	for id, m := range p.members {
		if m.conn == nil && now.Sub(m.lastSeen) > memberTimeout {
			delete(p.members, id)
			dropped = true
		}
	}
	return dropped
}

func (s *server) dropEmpty(p *party) {
	if len(p.members) == 0 && s.parties[p.code] == p {
		delete(s.parties, p.code)
	}
}

func (s *server) cleanup() {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	for _, p := range s.parties {
		if p.dropExpired(now) {
			p.notify(nil)
		}
		s.dropEmpty(p)
	}
	for client, w := range s.clients {
		if now.Sub(w.start) > time.Minute {
			delete(s.clients, client)
		}
	}
}

func (s *server) allow(client string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	w := s.clients[client]
	if w == nil || now.Sub(w.start) > time.Minute {
		w = &window{start: now}
		s.clients[client] = w
	}
	w.connects++
	return w.connects <= connectsPerMinute && w.misses < missesPerMinute
}

func (m *clientMessage) valid() bool {
	m.Name = cleanName(m.Name)
	if len(m.Runs) > maxRuns || len(m.Pickups) > maxPickups {
		return false
	}
	for _, r := range m.Runs {
		if r.ID == "" || len(r.ID) > 64 || len(r.Hash) > 64 || len(r.ItemsRev) > 64 || len(r.CostName) > maxText ||
			math.IsNaN(r.CostEx) || math.IsInf(r.CostEx, 0) {
			return false
		}
		if r.Items == nil {
			continue
		}
		if len(*r.Items) > maxItems {
			return false
		}
		for _, entry := range *r.Items {
			if entry.Key == "" || len(entry.Key) > maxText {
				return false
			}
		}
	}
	for _, entry := range m.Pickups {
		if entry.Key == "" || len(entry.Key) > maxText || len(entry.Hash) > 64 {
			return false
		}
	}
	return true
}

func receive(ctx context.Context, socket *websocket.Conn, value any) error {
	_, data, err := socket.Read(ctx)
	if err != nil {
		return err
	}
	if json.Unmarshal(data, value) != nil {
		return errBadRequest
	}
	return nil
}

func send(ctx context.Context, socket *websocket.Conn, value any) error {
	data, err := json.Marshal(value)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, writeTimeout)
	defer cancel()
	return socket.Write(ctx, websocket.MessageText, data)
}

// clientAddress is what the request limits are counted by. Behind the local reverse proxy every
// connection comes from this machine, so there (and only there) its headers name the client:
// Cloudflare's own header first, as X-Real-IP is just a Cloudflare edge for proxied requests.
func clientAddress(r *http.Request) string {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	if ip := net.ParseIP(host); ip != nil && ip.IsLoopback() {
		for _, header := range []string{"CF-Connecting-IP", "X-Real-IP"} {
			if forwarded := net.ParseIP(strings.TrimSpace(r.Header.Get(header))); forwarded != nil {
				return forwarded.String()
			}
		}
	}
	return host
}

func publicID(key string) string {
	sum := sha256.Sum256([]byte(key))
	return hex.EncodeToString(sum[:8])
}

func newCode() string {
	random := make([]byte, codeLength)
	_, _ = rand.Read(random) // never fails since Go 1.24
	for i, b := range random {
		random[i] = codeAlphabet[int(b)%len(codeAlphabet)] // 32 letters: no modulo bias
	}
	return string(random)
}

func validCode(code string) bool {
	if len(code) != codeLength {
		return false
	}
	for _, r := range code {
		if !strings.ContainsRune(codeAlphabet, r) {
			return false
		}
	}
	return true
}

func cleanName(name string) string {
	name = strings.TrimSpace(strings.Map(func(r rune) rune {
		if !unicode.IsPrint(r) {
			return -1
		}
		return r
	}, name))
	if utf8.RuneCountInString(name) > maxNameRunes {
		name = string([]rune(name)[:maxNameRunes])
	}
	if name == "" {
		return "Exile"
	}
	return name
}
