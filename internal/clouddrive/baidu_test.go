package clouddrive

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

func TestBaidu(t *testing.T) {
	const film = "0123456789abcdefghij"
	var mu sync.Mutex
	access, refresh, renewed, links, dead := "a1", "r1", 0, 0, false
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		js := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		q := r.URL.Query()
		switch r.URL.Path {
		case "/baiduyun/requests":
			http.SetCookie(w, &http.Cookie{Name: "server_use", Value: q.Get("server_use")})
			js(map[string]any{"text": srv.URL + "/authorize?client_id=x"})
			return
		case "/baiduyun/callback":
			if c, err := r.Cookie("server_use"); err != nil || c.Value != "true" || q.Get("code") != "yes" {
				t.Error("the token service wasn't asked as before", err)
			}
			b, _ := json.Marshal(map[string]any{"access_token": access, "refresh_token": refresh})
			w.Header().Set("Location", "/#"+base64.StdEncoding.EncodeToString(b))
			w.WriteHeader(302)
			return
		case "/baiduyun/renewapi":
			if dead || q.Get("refresh_ui") != refresh {
				w.WriteHeader(500)
				js(map[string]any{"text": "refresh token has been used"})
				return
			}
			renewed++
			access, refresh = fmt.Sprint("a", renewed+1), fmt.Sprint("r", renewed+1)
			js(map[string]any{"access_token": access, "refresh_token": refresh})
			return
		case "/cdn":
			if r.UserAgent() != baiduAgent {
				w.WriteHeader(403)
				return
			}
			http.ServeContent(w, r, "", time.Time{}, strings.NewReader(film))
			return
		}
		if q.Get("access_token") != access {
			js(map[string]any{"errno": 111})
			return
		}
		switch r.URL.Path {
		case "/nas":
			js(map[string]any{"errno": 0})
		case "/file":
			switch q.Get("dir") {
			case "/":
				js(map[string]any{"errno": 0, "list": []any{map[string]any{"fs_id": 1, "path": "/影片", "server_filename": "影片", "isdir": 1}}})
			case "/影片":
				js(map[string]any{"errno": 0, "list": []any{map[string]any{"fs_id": 987654321012345, "path": "/影片/film.mkv", "server_filename": "film.mkv", "size": len(film), "local_mtime": 1766000000}}})
			default:
				js(map[string]any{"errno": -9})
			}
		case "/multimedia":
			if q.Get("fsids") != "[987654321012345]" {
				t.Error(q)
			}
			links++
			js(map[string]any{"errno": 0, "list": []any{map[string]any{"dlink": fmt.Sprintf("%s/d?n=%d", srv.URL, links)}}})
		case "/d":
			if q.Get("n") != fmt.Sprint(links) {
				w.WriteHeader(403)
				return
			}
			http.Redirect(w, r, "/cdn", http.StatusFound)
		}
	}))
	defer srv.Close()
	old := *baiduAt
	defer func() { *baiduAt = old }()
	baiduAt.api, baiduAt.tokens = srv.URL, srv.URL

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	p, err := SignInPage(ctx, "baidu")
	if err != nil || !strings.Contains(p.URL, "/authorize") || p.Ends != srv.URL+"/baiduyun/callback" {
		t.Fatal(err, p)
	}
	if _, err := SignInByTicket(ctx, "baidu", "https://example.com/baiduyun/callback?code=yes"); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal(err)
	}
	if _, err = SignInPage(ctx, "baidu"); err != nil {
		t.Fatal(err)
	}
	secret, err := SignInByTicket(ctx, "baidu", p.Ends+"?code=yes")
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	s, host := Open(dir), drives.NewHost("baidu")
	if err := s.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	if _, body, err := ask(t, s, "PROPFIND", host, "/%E5%BD%B1%E7%89%87", "Depth", "1"); err != nil || !strings.Contains(body, "film.mkv") {
		t.Fatal(err, body)
	}
	const path = "/%E5%BD%B1%E7%89%87/film.mkv"
	if _, body, err := ask(t, s, "GET", host, path, "Range", "bytes=3-7"); err != nil || body != film[3:8] {
		t.Fatal(err, body)
	}

	// The token runs out while several ask: it is renewed once, and kept.
	mu.Lock()
	access = "gone"
	mu.Unlock()
	var wg sync.WaitGroup
	d, _ := s.face(host)
	for range 6 {
		wg.Go(func() {
			if err := d.drive.Check(ctx); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if renewed != 1 {
		t.Fatal("renewed", renewed)
	}
	s = Open(dir)
	if _, body, err := ask(t, s, "GET", host, path); err != nil || body != film || renewed != 1 {
		t.Fatal(err, body, renewed)
	}
	links++ // the link runs out
	if _, body, err := ask(t, s, "GET", host, path); err != nil || body != film {
		t.Fatal(err, body)
	}
	if resp, _, _ := ask(t, s, "PROPFIND", host, "/nothing"); resp.StatusCode != 404 {
		t.Fatal(resp.Status)
	}
	mu.Lock()
	access, dead = "gone", true
	mu.Unlock()
	if _, _, err := ask(t, Open(dir), "PROPFIND", host, "/"); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal(err)
	}
}

func TestHandOver(t *testing.T) {
	HandHost = "127.0.0.1"
	defer func() { HandHost = "" }()
	h, err := WaitForPhone("baidu", "客厅 TV")
	if err != nil {
		t.Fatal(err)
	}
	tv, err := ReadCode(h.Code)
	if err != nil || tv.Name != "客厅 TV" || tv.Kind != "baidu" {
		t.Fatal(err, tv)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	// Not for this television, and nonsense.
	other, err := WaitForPhone("baidu", "x")
	if err != nil {
		t.Fatal(err)
	}
	wrong, _ := ReadCode(other.Code)
	wrong.to = tv.to
	var f *Fault
	if err := wrong.Send(ctx, Secret{"a": "1"}); !errors.As(err, &f) || f.Code != http.StatusForbidden {
		t.Fatal(err)
	}
	if err := tv.Send(ctx, Secret{"refresh": "secret"}); err != nil {
		t.Fatal(err)
	}
	if err := tv.Send(ctx, Secret{"refresh": "again"}); err == nil {
		t.Fatal("taken twice")
	}
	s, err := h.Wait(ctx)
	if err != nil || s["refresh"] != "secret" {
		t.Fatal(err, s)
	}
	short, stop := context.WithTimeout(ctx, 20*time.Millisecond)
	defer stop()
	if _, err := other.Wait(short); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatal(err)
	}
	HandHost = ""
	for _, bad := range []string{h.Code, "https://example.com", strings.Replace(h.Code, "127.0.0.1", "8.8.8.8", 1), strings.Replace(h.Code, "kind=baidu", "kind=nobody", 1)} {
		if _, err := ReadCode(bad); err == nil {
			t.Error("read", bad)
		}
	}
}
