package drives

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"
)

// stubList is an OpenList with one drive, for what the real one only does
// with an account.
type stubList struct {
	mu      sync.Mutex
	driver  string
	fault   string // what the drive says to a request; "" when it is open
	update  string // what it says when it is opened again; "" opens it
	link    string // what it says when asked for a file's address
	updates int
}

func (s *stubList) serve(t *testing.T, host string) *http.Client {
	t.Helper()
	answer := func(w http.ResponseWriter, said string, data any) {
		code, msg := 200, "success"
		if said != "" {
			code, msg = 500, said
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"code": code, "message": msg, "data": data})
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/api/auth/login", func(w http.ResponseWriter, _ *http.Request) { answer(w, "", map[string]string{"token": "t"}) })
	mux.HandleFunc("/api/admin/storage/list", func(w http.ResponseWriter, _ *http.Request) {
		answer(w, "", map[string]any{"content": []storage{{ID: 7, MountPath: mountOf(host), Driver: s.driver, Addition: `{"username":"u"}`}}})
	})
	mux.HandleFunc("/api/admin/storage/update", func(w http.ResponseWriter, r *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		var got storage
		if _ = json.NewDecoder(r.Body).Decode(&got); got.ID != 7 || got.Addition != `{"username":"u"}` {
			t.Errorf("the drive lost its sign-in: %+v", got)
		}
		s.updates++
		if s.update == "" {
			s.fault = ""
		}
		answer(w, s.update, nil)
	})
	mux.HandleFunc("/api/fs/list", func(w http.ResponseWriter, _ *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		answer(w, s.fault, nil)
	})
	mux.HandleFunc("/api/fs/link", func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		if !strings.Contains(string(b), mountOf(host)+"/电影/a b.mkv") {
			t.Errorf("asked for %s", b)
		}
		answer(w, s.link, nil)
	})
	mux.HandleFunc("/dav/", func(w http.ResponseWriter, _ *http.Request) {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.fault != "" || s.link != "" {
			w.WriteHeader(500)
			return
		}
		_, _ = io.WriteString(w, "film")
	})
	ts := httptest.NewServer(mux)
	t.Cleanup(ts.Close)
	u, _ := url.Parse(ts.URL)
	port, _ := strconv.Atoi(u.Port())
	dir := t.TempDir()
	note, _ := json.Marshal(runNote{Port: port, PID: 1})
	_ = os.WriteFile(filepath.Join(dir, "run.json"), note, 0o600)
	old := Default.Load()
	t.Cleanup(func() { Default.Store(old) })
	Default.Store(NewAt(dir, func() string { return "adopted" }))
	return &http.Client{Transport: Transport{Base: http.DefaultTransport}}
}

const stubHost = "thunder-0011223344.drive.invalid"

func filmAt() string {
	return "http://" + stubHost + DavPath(stubHost) + "/" + url.PathEscape("电影") + "/a%20b.mkv"
}

func TestDriveThatDidNotOpenIsOpenedAgain(t *testing.T) {
	s := &stubList{driver: "Thunder", fault: "failed get objs: failed to list objs: empty token"}
	c := s.serve(t, stubHost)
	resp, err := c.Get(filmAt())
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 || string(b) != "film" || s.updates != 1 {
		t.Fatalf("%d %q after %d tries", resp.StatusCode, b, s.updates)
	}
}

// The drive wants the sign-in confirmed: the user is asked to sign in, and
// the password isn't sent again and again.
func TestDriveThatRefusesTheSignIn(t *testing.T) {
	s := &stubList{driver: "Thunder", fault: "failed get objs: storage not init: storage status: x", update: "failed init storage: review_panel <div>…</div>"}
	c := s.serve(t, stubHost)
	for range 4 {
		if _, err := c.Get(filmAt()); !errors.Is(err, ErrSignIn) {
			t.Fatalf("%v", err)
		}
		Default.Load().forget(stubHost)
	}
	if s.updates != 1 {
		t.Fatalf("signed in %d times", s.updates)
	}
}

// No network is no reason to sign in again.
func TestDriveOutOfReachIsNotSignedOut(t *testing.T) {
	s := &stubList{driver: "Thunder", fault: "empty token", update: `failed init storage: Post "https://x.example/login?key=secret": dial tcp: lookup x.example: no such host`}
	c := s.serve(t, stubHost)
	_, err := c.Get(filmAt())
	if err == nil || errors.Is(err, ErrSignIn) {
		t.Fatalf("%v", err)
	}
	if said, ok := Words(err); !ok || strings.Contains(said, "secret") || !strings.Contains(said, "no such host") {
		t.Fatalf("%q", said)
	}
}

func TestRefusedFilmSaysWhy(t *testing.T) {
	s := &stubList{driver: "115 Cloud", link: "failed get link: 该文件暂时无法下载"}
	c := s.serve(t, stubHost)
	_, err := c.Get(filmAt())
	if said, _ := Words(err); said != "该文件暂时无法下载" || errors.Is(err, ErrSignIn) {
		t.Fatalf("%q from %v", said, err)
	}
	if s.updates != 0 {
		t.Fatal("an open drive was opened again")
	}
}

func TestPasswordDrivesKeepOpenListRunning(t *testing.T) {
	for driver, want := range map[string]bool{"Thunder": true, "ThunderBrowser": true, "Quark": false, "115 Cloud": false} {
		(&stubList{driver: driver}).serve(t, stubHost)
		p, err := Default.Load().ensure(context.Background())
		if err != nil {
			t.Fatal(err)
		}
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		if got := p.keepsRunning(ctx); got != want {
			t.Errorf("%s: %v", driver, got)
		}
		cancel()
	}
}
