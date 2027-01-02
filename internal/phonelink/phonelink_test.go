package phonelink

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func lab(t *testing.T, h Handler) *Server {
	t.Helper()
	Host = "127.0.0.1"
	s, err := Listen(h)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { s.Close(); Host = "" })
	return s
}

func get(t *testing.T, address string) (int, string, http.Header) {
	t.Helper()
	r, err := http.Get(address)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(r.Body)
	return r.StatusCode, string(b), r.Header
}

func TestAPhoneAsks(t *testing.T) {
	s := lab(t, func(_ context.Context, op string, in json.RawMessage) (any, error) {
		if op != "echo" {
			return nil, errors.New("no " + op)
		}
		return in, nil
	})
	code := s.Setup()
	for _, c := range []string{code, AppLink(code, "Wohnzimmer")} {
		tv, err := Read(c)
		if err != nil {
			t.Fatal(c, err)
		}
		var out struct{ A string }
		if err := tv.Ask(t.Context(), "echo", map[string]string{"A": "密码"}, &out); err != nil || out.A != "密码" {
			t.Fatal(out, err)
		}
		if err := tv.Ask(t.Context(), "other", nil, nil); err == nil || err.Error() != "no other" {
			t.Fatal(err)
		}
	}
	if tv, _ := Read(AppLink(code, "Wohnzimmer")); tv.Name != "Wohnzimmer" {
		t.Fatal(tv.Name)
	}
}

// Nobody without the code is heard, and nothing recorded counts twice.
func TestStrangers(t *testing.T) {
	calls := 0
	s := lab(t, func(context.Context, string, json.RawMessage) (any, error) { calls++; return 1, nil })
	post := func(b []byte, host string) int {
		r, _ := http.NewRequest(http.MethodPost, "http://"+s.addr+"/api", bytes.NewReader(b))
		if host != "" {
			r.Host = host
		}
		resp, err := http.DefaultClient.Do(r)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		return resp.StatusCode
	}
	q := []byte(`{"id":"0123456789abcdef","op":"x"}`)
	var key Key
	if n := post(Seal(&key, q), ""); n != http.StatusGone {
		t.Error("before a code is shown", n)
	}
	s.Setup()
	if n := post(Seal(&key, q), ""); n != http.StatusForbidden {
		t.Error("another key", n)
	}
	if n := post(q, ""); n != http.StatusForbidden {
		t.Error("unsealed", n)
	}
	box := Seal(&s.key, q)
	if n := post(box, "evil.example:80"); n != http.StatusMisdirectedRequest {
		t.Error("by another name", n)
	}
	if calls != 0 {
		t.Fatal("heard", calls)
	}
	if n := post(box, ""); n != http.StatusOK || calls != 1 {
		t.Error(n, calls)
	}
	if n := post(box, ""); n != http.StatusConflict || calls != 1 {
		t.Error("the same again", n, calls)
	}
}

func TestItEnds(t *testing.T) {
	s := lab(t, func(context.Context, string, json.RawMessage) (any, error) { return 1, nil })
	was := Linger
	defer func() { Linger = was }()
	code := s.Setup()
	tv, _ := Read(code)
	s.Leave()
	if err := tv.Ask(t.Context(), "x", nil, nil); err != nil {
		t.Fatal("in the middle of something", err)
	}
	if s.Setup() != code {
		t.Error("shown again it is the same code")
	}
	// A page with pictures goes on, the code doesn't.
	s.Shots(t.TempDir())
	Linger = -time.Second
	s.Leave()
	if err := tv.Ask(t.Context(), "x", nil, nil); !errors.Is(err, ErrGone) {
		t.Fatal(err)
	}
	time.Sleep(150 * time.Millisecond)
	if at := s.Setup(); at == code || at == "" {
		t.Error("the next one has another key", at)
	}
	if err := tv.Ask(t.Context(), "x", nil, nil); !errors.Is(err, ErrGone) {
		t.Fatal("with the old key", err)
	}
}

// With nothing left to do nobody listens any more.
func TestThePortCloses(t *testing.T) {
	s := lab(t, func(context.Context, string, json.RawMessage) (any, error) { return 1, nil })
	was := Linger
	defer func() { Linger = was }()
	Linger = 20 * time.Millisecond
	tv, _ := Read(s.Setup())
	s.Leave()
	s.Setup() // back before it ended
	time.Sleep(200 * time.Millisecond)
	if err := tv.Ask(t.Context(), "x", nil, nil); err != nil {
		t.Fatal("it is on the screen", err)
	}
	s.Leave()
	time.Sleep(200 * time.Millisecond)
	if s.Alive() || s.Setup() != "" || s.Shots(t.TempDir()) != "" {
		t.Error("it still listens")
	}
	if err := tv.Ask(t.Context(), "x", nil, nil); !errors.Is(err, ErrGone) {
		t.Error(err)
	}
}

// Somebody between the two sends the phone its own words back: no answer.
func TestAMirror(t *testing.T) {
	m := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { _, _ = io.Copy(w, r.Body) }))
	defer m.Close()
	Host = "127.0.0.1"
	defer func() { Host = "" }()
	tv, err := Read("http://" + strings.TrimPrefix(m.URL, "http://") + "/#" + strings.Repeat("A", 43))
	if err != nil {
		t.Fatal(err)
	}
	if err := tv.Ask(t.Context(), "give", nil, nil); !errors.Is(err, ErrSilent) {
		t.Error("taken for an answer", err)
	}
}

func TestCodesOfOthers(t *testing.T) {
	key := strings.Repeat("A", 43)
	for _, c := range []string{"", "https://example.com/#" + key, "http://8.8.8.8:80/#" + key, "http://example.com:80/#" + key, "http://192.168.1.2:80/#short", "http://127.0.0.1:80/#" + key, "myplayergo://drive?to=192.168.1.2:80&key=" + key, "myplayergo://tv?to=1.1.1.1:80&key=" + key} {
		if tv, err := Read(c); err == nil {
			t.Error(c, tv)
		}
	}
	if _, err := Read("http://192.168.1.2:8000/#" + key); err != nil {
		t.Error(err)
	}
}

func TestShots(t *testing.T) {
	s := lab(t, nil)
	dir := t.TempDir()
	put := func(n, v string) {
		if err := os.WriteFile(filepath.Join(dir, n), []byte(v), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	put("1.jpg", "one")
	put("secret.txt", "no")
	at := s.Shots(dir)
	if n, b, _ := get(t, at); n != 200 || !strings.Contains(b, "<html") {
		t.Fatal(n)
	}
	if _, b, _ := get(t, at+"list"); strings.TrimSpace(b) != `["1.jpg"]` {
		t.Error(b)
	}
	put("2.jpg", "two")
	if _, b, _ := get(t, at+"list"); strings.TrimSpace(b) != `["1.jpg","2.jpg"]` {
		t.Error("one that came later", b)
	}
	if n, b, h := get(t, at+"2.jpg?save"); n != 200 || b != "two" || !strings.Contains(h.Get("Content-Disposition"), "attachment") {
		t.Error(n, b, h)
	}
	for _, p := range []string{at + "secret.txt", at + "..%2Fsecret.txt", "http://" + s.addr + "/p/other/1.jpg", "http://" + s.addr + "/p//list"} {
		if n, b, _ := get(t, p); n == 200 {
			t.Error(p, b)
		}
	}
	if s.Shots(dir) != at {
		t.Error("the same page for the same pictures")
	}
}
