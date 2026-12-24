package main

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	// No 0/O or 1/I, so a code can be read out loud.
	codeAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
	codeLength   = 6

	maxMembers    = 6
	maxParties    = 5000
	maxNameRunes  = 24
	maxItems      = 1000
	maxItemKey    = 300
	maxBody       = 512 << 10
	offlineAfter  = 20 * time.Second
	memberTimeout = 30 * time.Minute

	// Per client address: a full party behind one router syncs well inside this budget.
	requestsPerMinute = 240
	// Unknown codes are what guessing looks like, so they get a much smaller one.
	missesPerMinute = 15
)

type summary struct {
	League        string  `json:"league"`
	MapName       string  `json:"mapName"`
	InMap         bool    `json:"inMap"`
	GameConnected bool    `json:"gameConnected"`
	TotalProfitEx float64 `json:"totalProfitEx"`
	PerHourEx     float64 `json:"perHourEx"`
	MapCount      int     `json:"mapCount"`
	ActiveMs      int64   `json:"activeMs"`
	Kills         [4]int  `json:"kills"`
}

type item struct {
	Key   string `json:"key"`
	Count int64  `json:"count"`
}

type member struct {
	id       string
	name     string
	order    int
	lastSeen time.Time
	summary  summary
	itemsRev string
	items    []item
}

type party struct {
	members map[string]*member // by public id
	joins   int
}

type window struct {
	start            time.Time
	requests, misses int
}

type server struct {
	mu      sync.Mutex
	parties map[string]*party
	clients map[string]*window
	now     func() time.Time
}

type syncRequest struct {
	// Key is the member's secret. Other members only ever see the id derived from it.
	Key  string `json:"key"`
	Name string `json:"name"`
	// Rejoin is set by a client that was already in this party: the party is recreated under the
	// same code if the server has restarted or dropped it in the meantime.
	Rejoin   bool    `json:"rejoin"`
	Summary  summary `json:"summary"`
	ItemsRev string  `json:"itemsRev"`
	// Items is only present when the client believes the server does not have ItemsRev yet.
	Items *[]item `json:"items"`
	// Known maps member ids to the item revision this client already holds.
	Known map[string]string `json:"known"`
}

type memberView struct {
	ID       string  `json:"id"`
	Name     string  `json:"name"`
	Online   bool    `json:"online"`
	Summary  summary `json:"summary"`
	ItemsRev string  `json:"itemsRev"`
	Items    *[]item `json:"items,omitempty"`
}

type syncResponse struct {
	Code      string       `json:"code"`
	Self      string       `json:"self"`
	NeedItems bool         `json:"needItems"`
	Members   []memberView `json:"members"`
}

type apiError struct {
	status int
	code   string
}

func (e *apiError) Error() string { return e.code }

var (
	errBadRequest  = &apiError{http.StatusBadRequest, "bad_request"}
	errNotFound    = &apiError{http.StatusNotFound, "party_not_found"}
	errFull        = &apiError{http.StatusConflict, "party_full"}
	errRateLimited = &apiError{http.StatusTooManyRequests, "rate_limited"}
	errBusy        = &apiError{http.StatusServiceUnavailable, "server_full"}
)

func newServer() *server {
	return &server{parties: map[string]*party{}, clients: map[string]*window{}, now: time.Now}
}

func (s *server) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("ok\n")) })
	mux.HandleFunc("POST /v1/parties", s.handle(func(_ *http.Request, _ string, request *syncRequest) (any, error) {
		return s.create(request)
	}))
	mux.HandleFunc("POST /v1/parties/{code}/sync", s.handle(func(r *http.Request, client string, request *syncRequest) (any, error) {
		return s.sync(normalizeCode(r.PathValue("code")), client, request)
	}))
	mux.HandleFunc("POST /v1/parties/{code}/leave", s.handle(func(r *http.Request, _ string, request *syncRequest) (any, error) {
		s.leave(normalizeCode(r.PathValue("code")), request)
		return struct{}{}, nil
	}))
	return mux
}

func (s *server) handle(action func(*http.Request, string, *syncRequest) (any, error)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		client := clientAddress(r)
		if !s.allow(client) {
			writeError(w, errRateLimited)
			return
		}
		var request syncRequest
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, maxBody)).Decode(&request) != nil || !request.valid() {
			writeError(w, errBadRequest)
			return
		}
		result, err := action(r, client, &request)
		if err != nil {
			writeError(w, err)
			return
		}
		writeJSON(w, http.StatusOK, result)
	}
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

func (r *syncRequest) valid() bool {
	r.Name = cleanName(r.Name)
	if len(r.Key) < 16 || len(r.Key) > 128 || len(r.ItemsRev) > 64 || len(r.Known) > maxMembers*2 ||
		len(r.Summary.League) > 128 || len(r.Summary.MapName) > 256 {
		return false
	}
	if r.Items != nil {
		if len(*r.Items) > maxItems {
			return false
		}
		for _, entry := range *r.Items {
			if entry.Key == "" || len(entry.Key) > maxItemKey {
				return false
			}
		}
	}
	return true
}

func (s *server) create(request *syncRequest) (*syncResponse, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.parties) >= maxParties {
		return nil, errBusy
	}
	code := newCode()
	for s.parties[code] != nil {
		code = newCode()
	}
	s.parties[code] = &party{members: map[string]*member{}}
	return s.update(code, request)
}

func (s *server) sync(code, client string, request *syncRequest) (*syncResponse, error) {
	if !validCode(code) {
		return nil, errNotFound
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.parties[code] == nil {
		if !request.Rejoin {
			return nil, s.miss(client)
		}
		if len(s.parties) >= maxParties {
			return nil, errBusy
		}
		s.parties[code] = &party{members: map[string]*member{}}
	}
	return s.update(code, request)
}

// update stores the sender's state and returns everyone's. The caller holds the lock.
func (s *server) update(code string, request *syncRequest) (*syncResponse, error) {
	now := s.now()
	p := s.parties[code]
	id := publicID(request.Key)
	self := p.members[id]
	if self == nil {
		p.dropExpired(now)
		if len(p.members) >= maxMembers {
			return nil, errFull
		}
		p.joins++
		self = &member{id: id, order: p.joins}
		p.members[id] = self
	}
	self.name = request.Name
	self.lastSeen = now
	self.summary = request.Summary
	if request.Items != nil {
		self.items = *request.Items
		self.itemsRev = request.ItemsRev
	}

	response := &syncResponse{Code: code, Self: id, NeedItems: self.itemsRev != request.ItemsRev}
	ordered := make([]*member, 0, len(p.members))
	for _, m := range p.members {
		ordered = append(ordered, m)
	}
	sort.Slice(ordered, func(i, j int) bool { return ordered[i].order < ordered[j].order })
	for _, m := range ordered {
		view := memberView{
			ID: m.id, Name: m.name, Online: now.Sub(m.lastSeen) < offlineAfter,
			Summary: m.summary, ItemsRev: m.itemsRev,
		}
		if known, ok := request.Known[m.id]; !ok || known != m.itemsRev {
			// The slice is replaced on update, never modified, so it is safe to encode unlocked.
			items := m.items
			if items == nil {
				items = []item{}
			}
			view.Items = &items
		}
		response.Members = append(response.Members, view)
	}
	return response, nil
}

func (s *server) leave(code string, request *syncRequest) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if p := s.parties[code]; p != nil {
		delete(p.members, publicID(request.Key))
		if len(p.members) == 0 {
			delete(s.parties, code)
		}
	}
}

func (p *party) dropExpired(now time.Time) {
	for id, m := range p.members {
		if now.Sub(m.lastSeen) > memberTimeout {
			delete(p.members, id)
		}
	}
}

func (s *server) cleanup() {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := s.now()
	for code, p := range s.parties {
		p.dropExpired(now)
		if len(p.members) == 0 {
			delete(s.parties, code)
		}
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
	w.requests++
	return w.requests <= requestsPerMinute && w.misses < missesPerMinute
}

// miss records a lookup of an unknown code. The caller holds the lock.
func (s *server) miss(client string) error {
	if w := s.clients[client]; w != nil {
		w.misses++
	}
	return errNotFound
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

func normalizeCode(code string) string { return strings.ToUpper(strings.TrimSpace(code)) }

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

func writeError(w http.ResponseWriter, err error) {
	var api *apiError
	if !errors.As(err, &api) {
		api = &apiError{http.StatusInternalServerError, "internal_error"}
	}
	writeJSON(w, api.status, map[string]string{"error": api.code})
}

func writeJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}
