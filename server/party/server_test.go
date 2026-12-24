package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/coder/websocket"
)

const alice, bob = "alice-secret-key-0001", "bob-secret-key-000002"

type reply struct {
	partyView
	Error string `json:"error"`
}

func dial(t *testing.T, url string, first clientMessage) *websocket.Conn {
	t.Helper()
	socket, _, err := websocket.Dial(context.Background(), url+"/v2/party", nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { socket.CloseNow() })
	write(t, socket, first)
	return socket
}

func write(t *testing.T, socket *websocket.Conn, message clientMessage) {
	t.Helper()
	if err := send(context.Background(), socket, message); err != nil {
		t.Fatal(err)
	}
}

// next returns the first message that satisfies the condition.
func next(t *testing.T, socket *websocket.Conn, accept func(reply) bool) reply {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	for {
		_, data, err := socket.Read(ctx)
		if err != nil {
			t.Fatal(err)
		}
		var value reply
		_ = json.Unmarshal(data, &value)
		if accept(value) {
			return value
		}
	}
}

func start(t *testing.T) (*server, string) {
	s := newServer()
	web := httptest.NewServer(s.handler())
	t.Cleanup(web.Close)
	return s, web.URL
}

func members(count int) func(reply) bool {
	return func(r reply) bool { return len(r.Members) == count }
}

func TestUpdatesArePushedAndItemsSentOnce(t *testing.T) {
	_, url := start(t)
	orb := &[]item{{"orb", 3}}
	a := dial(t, url, clientMessage{Op: "create", Key: alice, Name: "Alice", Runs: []run{{ID: "m1", Hash: "H", ItemsRev: "1", Items: orb}}})
	created := next(t, a, members(1))
	if !validCode(created.Code) || !created.Members[0].Host {
		t.Fatalf("create: %+v", created)
	}
	b := dial(t, url, clientMessage{Op: "join", Code: created.Code, Key: bob, Name: "Bob"})
	joined := next(t, b, members(2))
	if joined.Members[1].Host || (*joined.Members[0].Runs[0].Items)[0].Count != 3 {
		t.Fatalf("join: %+v", joined)
	}
	next(t, a, members(2))

	write(t, a, clientMessage{Op: "state", Name: "Alice", Runs: []run{{ID: "m1", Hash: "H", ItemsRev: "1", Kills: [4]int{7}}}, Pickups: []pickup{{1, "H", "orb", 1}}})
	pushed := next(t, b, func(r reply) bool { return len(r.Members[0].Pickups) == 1 })
	if pushed.Members[0].Runs[0].Kills[0] != 7 || pushed.Members[0].Runs[0].Items != nil {
		t.Fatalf("push: %+v", pushed)
	}

	// The host goes offline but stays the host; leaving hands the role over.
	a.CloseNow()
	next(t, b, func(r reply) bool { return !r.Members[0].Online && r.Members[0].Host })
	a = dial(t, url, clientMessage{Op: "join", Code: created.Code, Key: alice, Rejoin: true, Host: true})
	next(t, b, func(r reply) bool { return r.Members[0].Online })
	write(t, a, clientMessage{Op: "leave"})
	left := next(t, b, members(1))
	if !left.Members[0].Host {
		t.Fatalf("leave: %+v", left)
	}
}

func TestRejoinRecreatesThePartyWithItsHost(t *testing.T) {
	_, url := start(t)
	failed := next(t, dial(t, url, clientMessage{Op: "join", Code: "ABCDEF", Key: alice}), func(reply) bool { return true })
	if failed.Error != string(errNotFound) {
		t.Fatalf("unknown code: %+v", failed)
	}
	b := dial(t, url, clientMessage{Op: "join", Code: "abcdef", Key: bob, Name: "Bob", Rejoin: true})
	if r := next(t, b, members(1)); r.Code != "ABCDEF" {
		t.Fatalf("rejoin: %+v", r)
	}
	dial(t, url, clientMessage{Op: "join", Code: "ABCDEF", Key: alice, Name: "Alice", Rejoin: true, Host: true})
	if r := next(t, b, members(2)); r.Members[0].Name != "Alice" || !r.Members[0].Host {
		t.Fatalf("host: %+v", r)
	}
}

func TestPartyLimitAndExpiry(t *testing.T) {
	s, url := start(t)
	first := dial(t, url, clientMessage{Op: "create", Key: alice})
	code := next(t, first, members(1)).Code
	sockets := []*websocket.Conn{first}
	for i := 1; i < maxMembers; i++ {
		socket := dial(t, url, clientMessage{Op: "join", Code: code, Key: bob + string(rune('a'+i))})
		next(t, socket, members(i+1))
		sockets = append(sockets, socket)
	}
	full := next(t, dial(t, url, clientMessage{Op: "join", Code: code, Key: "one-too-many-member"}), func(reply) bool { return true })
	if full.Error != string(errFull) {
		t.Fatalf("full party: %+v", full)
	}
	for _, socket := range sockets[1:] {
		socket.CloseNow()
	}
	next(t, first, func(r reply) bool {
		online := 0
		for _, m := range r.Members {
			if m.Online {
				online++
			}
		}
		return online == 1
	})
	s.mu.Lock()
	s.now = func() time.Time { return time.Now().Add(memberTimeout + time.Minute) }
	s.mu.Unlock()
	s.cleanup()
	next(t, first, members(1))
}

func TestGuessingCodesIsLimited(t *testing.T) {
	_, url := start(t)
	var last reply
	for range missesPerMinute + 1 {
		last = next(t, dial(t, url, clientMessage{Op: "join", Code: "ABCDEF", Key: alice}), func(reply) bool { return true })
	}
	if last.Error != string(errRateLimited) {
		t.Fatalf("guessing: %+v", last)
	}
}

func TestInvalidMessagesAreRejected(t *testing.T) {
	many := make([]item, maxItems+1)
	for _, message := range []clientMessage{
		{Runs: []run{{ID: "m", Items: &many}}},
		{Runs: []run{{ID: "m", Items: &[]item{{"", 1}}}}},
		{Runs: make([]run, maxRuns+1)},
		{Pickups: make([]pickup, maxPickups+1)},
	} {
		if message.valid() {
			t.Fatalf("accepted %d runs, %d pickups", len(message.Runs), len(message.Pickups))
		}
	}
	_, url := start(t)
	if r := next(t, dial(t, url, clientMessage{Op: "create", Key: "short"}), func(reply) bool { return true }); r.Error != string(errBadRequest) {
		t.Fatalf("short key: %+v", r)
	}
}

func TestClientAddressTrustsHeadersOnlyFromTheLocalProxy(t *testing.T) {
	request := httptest.NewRequest(http.MethodPost, "/", nil)
	request.Header.Set("X-Real-IP", "172.68.0.1")
	request.RemoteAddr = "127.0.0.1:5000"
	if got := clientAddress(request); got != "172.68.0.1" {
		t.Fatal(got)
	}
	request.Header.Set("CF-Connecting-IP", "203.0.113.7")
	if got := clientAddress(request); got != "203.0.113.7" {
		t.Fatal(got)
	}
	request.RemoteAddr = "198.51.100.9:5000"
	if got := clientAddress(request); got != "198.51.100.9" {
		t.Fatal(got)
	}
}
