package main

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

const alice, bob = "alice-secret-key-0001", "bob-secret-key-000002"

func call(t *testing.T, s *server, path string, request syncRequest) (int, syncResponse) {
	t.Helper()
	body, _ := json.Marshal(request)
	recorder := httptest.NewRecorder()
	s.handler().ServeHTTP(recorder, httptest.NewRequest(http.MethodPost, path, bytes.NewReader(body)))
	var response syncResponse
	_ = json.Unmarshal(recorder.Body.Bytes(), &response)
	return recorder.Code, response
}

func TestMembersShareSummariesAndItems(t *testing.T) {
	s := newServer()
	status, created := call(t, s, "/v1/parties", syncRequest{Key: alice, Name: "Alice", ItemsRev: "1", Items: &[]item{{"orb", 3}}})
	if status != 200 || !validCode(created.Code) || created.NeedItems {
		t.Fatalf("create: %d %+v", status, created)
	}
	path := "/v1/parties/" + created.Code + "/sync"
	_, joined := call(t, s, path, syncRequest{Key: bob, Name: "Bob", Summary: summary{TotalProfitEx: 12.5}, ItemsRev: "7"})
	if len(joined.Members) != 2 || joined.Members[0].Name != "Alice" || (*joined.Members[0].Items)[0].Count != 3 {
		t.Fatalf("join: %+v", joined)
	}
	if !joined.NeedItems {
		t.Fatal("the server has to ask for a revision it never received")
	}
	_, known := call(t, s, path, syncRequest{Key: alice, Name: "Alice", ItemsRev: "1", Known: map[string]string{created.Self: "1"}})
	if known.Members[0].Items != nil || known.Members[1].Summary.TotalProfitEx != 12.5 {
		t.Fatalf("known items were sent again, or the summary is missing: %+v", known)
	}
}

func TestUnknownPartyLeaveAndRejoin(t *testing.T) {
	s := newServer()
	if status, _ := call(t, s, "/v1/parties/ABCDEF/sync", syncRequest{Key: alice}); status != 404 {
		t.Fatalf("unknown code: %d", status)
	}
	if status, r := call(t, s, "/v1/parties/abcdef/sync", syncRequest{Key: alice, Rejoin: true}); status != 200 || r.Code != "ABCDEF" {
		t.Fatalf("rejoin: %d %+v", status, r)
	}
	call(t, s, "/v1/parties/ABCDEF/leave", syncRequest{Key: alice})
	if len(s.parties) != 0 {
		t.Fatal("an empty party must be removed")
	}
}

func TestPartyLimitOfflineAndExpiry(t *testing.T) {
	s := newServer()
	now := time.Now()
	s.now = func() time.Time { return now }
	_, created := call(t, s, "/v1/parties", syncRequest{Key: alice})
	path := "/v1/parties/" + created.Code + "/sync"
	for i := 1; i < maxMembers; i++ {
		call(t, s, path, syncRequest{Key: bob + string(rune('a'+i))})
	}
	if status, _ := call(t, s, path, syncRequest{Key: "one-too-many-member"}); status != 409 {
		t.Fatalf("full party: %d", status)
	}
	now = now.Add(offlineAfter)
	if _, r := call(t, s, path, syncRequest{Key: alice}); !r.Members[0].Online || r.Members[1].Online {
		t.Fatalf("online state: %+v", r)
	}
	now = now.Add(memberTimeout + time.Second)
	s.cleanup()
	if len(s.parties) != 0 {
		t.Fatal("an abandoned party must expire")
	}
}

func TestGuessingCodesIsLimited(t *testing.T) {
	s := newServer()
	for range missesPerMinute {
		call(t, s, "/v1/parties/ABCDEF/sync", syncRequest{Key: alice})
	}
	if status, _ := call(t, s, "/v1/parties/ABCDEF/sync", syncRequest{Key: alice}); status != 429 {
		t.Fatalf("guessing: %d", status)
	}
}

func TestInvalidRequestsAreRejected(t *testing.T) {
	s := newServer()
	many := make([]item, maxItems+1)
	for _, request := range []syncRequest{{Key: "short"}, {Key: alice, Items: &many}, {Key: alice, Items: &[]item{{"", 1}}}} {
		if status, _ := call(t, s, "/v1/parties", request); status != 400 {
			t.Fatalf("accepted %+v: %d", request.Key, status)
		}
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
