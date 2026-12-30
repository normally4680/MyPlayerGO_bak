package clouddrive

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

func TestXbaseSign(t *testing.T) {
	// Taken from what OpenList's drivers make of the same.
	for id, want := range map[string]string{"thunder": "1.9a0a502ce8fb12bd26361838ec5da3db", "pikpak": "1.c6234b9a838b551f68ba68a407275e77"} {
		if got := xbaseSites[id].sign("0123456789abcdef0123456789abcdef", "1766000000000"); got != want {
			t.Errorf("%s: %s", id, got)
		}
	}
}

func TestXbase(t *testing.T) {
	for _, id := range []string{"thunder", "pikpak"} {
		t.Run(id, func(t *testing.T) { testXbase(t, id) })
	}
}

func testXbase(t *testing.T, id string) {
	const film = "0123456789abcdefghij"
	var mu sync.Mutex
	var device string
	n, codes, asked, links, shields, renewed, dead := 1, 0, 0, 0, 0, 0, false
	shield := ""
	site := xbaseSites[id]
	old := *site
	defer func() { *site = old; xbasePoll = 0 }()
	xbasePoll = time.Millisecond
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		js := func(code int, v any) { w.WriteHeader(code); _ = json.NewEncoder(w).Encode(v) }
		no := func(code int) {
			js(400, map[string]any{"error": "refused", "error_code": code, "error_description": "no"})
		}
		tokens := func() map[string]any {
			return map[string]any{"access_token": fmt.Sprint("a", n), "refresh_token": fmt.Sprint("r", n), "sub": "77", "expires_in": 7200}
		}
		var in map[string]any
		if r.Method == http.MethodPost {
			_ = json.NewDecoder(r.Body).Decode(&in)
			if in["client_id"] != site.client || in["client_secret"] != nil {
				t.Error("asked as somebody else", in)
			}
		}
		if r.URL.Path == "/dl" {
			if r.UserAgent() != site.reader || r.URL.Query().Get("n") != fmt.Sprint(links) || r.Header.Get("Authorization") != "" {
				w.WriteHeader(403)
				return
			}
			http.ServeContent(w, r, "", time.Time{}, strings.NewReader(film))
			return
		}
		if d := r.Header.Get("X-Device-Id"); device == "" && len(d) == 32 {
			device = d
		} else if d != device {
			t.Errorf("another device: %q, %q", d, device)
		}
		switch r.URL.Path {
		case "/v1/auth/device/code":
			codes++
			a := map[string]any{"device_code": fmt.Sprint("code", codes), "interval": 2, "expires_in": 120, "verification_uri_complete": "https://example.invalid/page"}
			if id == "thunder" {
				a["short_uri_complete"] = "https://example.invalid/short"
			}
			js(200, a)
			return
		case "/v1/auth/token":
			if in["grant_type"] == "refresh_token" {
				if dead || in["refresh_token"] != fmt.Sprint("r", n) {
					no(xbaseTaken)
					return
				}
				n++
				renewed++
				js(200, tokens())
				return
			}
			switch asked++; {
			case in["device_code"] == "code1" && asked == 3:
				no(7) // turned down: a new code
			case in["device_code"] == "code2" && asked > 5:
				js(200, tokens())
			default:
				no(xbasePending)
			}
			return
		case "/v1/shield/captcha/init":
			m := in["meta"].(map[string]any)
			if m["captcha_sign"] != site.sign(device, m["timestamp"].(string)) || m["user_id"] != "77" || !strings.HasPrefix(in["action"].(string), "GET:/drive/v1/files") {
				t.Error(in)
			}
			shields++
			shield = fmt.Sprint("s", shields)
			js(200, map[string]any{"captcha_token": shield, "expires_in": 300})
			return
		}
		if r.Header.Get("Authorization") != fmt.Sprint("Bearer a", n) || dead {
			no(xbaseNoToken)
			return
		}
		if r.Header.Get("X-Captcha-Token") != shield {
			no(xbaseShield)
			return
		}
		q := r.URL.Query()
		switch r.URL.Path {
		case "/drive/v1/files":
			switch q.Get("parent_id") + q.Get("page_token") {
			case "":
				js(200, map[string]any{"next_page_token": "p2", "files": []any{map[string]any{"kind": "drive#folder", "id": "D1", "name": "影片"}}})
			case "p2":
				js(200, map[string]any{"files": []any{map[string]any{"kind": "drive#file", "id": "F2", "name": "b.mkv", "size": "7"}}})
			case "D1":
				js(200, map[string]any{"files": []any{map[string]any{"kind": "drive#file", "id": "F1", "name": "film.mkv", "size": fmt.Sprint(len(film)), "modified_time": "2026-12-01T08:00:00.000+08:00"}}})
			default:
				no(5)
			}
		case "/drive/v1/files/F1":
			links++
			js(200, map[string]any{"web_content_link": fmt.Sprintf("%s/dl?n=%d", srv.URL, links)})
		default:
			no(5)
		}
	}))
	defer srv.Close()
	site.accounts, site.files = srv.URL, srv.URL+"/drive/v1/files"

	ctx := context.Background()
	shown := []string{}
	secret, err := SignInByCode(ctx, id, func(c Code) { shown = append(shown, c.Text) })
	if err != nil {
		t.Fatal(err)
	}
	want := map[string]string{"thunder": "https://example.invalid/short", "pikpak": "https://example.invalid/page"}[id]
	if len(shown) != 2 || shown[0] != want || secret["refresh"] != "r1" || secret["user"] != "77" || secret["device"] != device {
		t.Fatal(shown, secret)
	}

	set := Open(t.TempDir())
	host := drives.NewHost(id)
	if err := set.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	f, err := set.face(host)
	if err != nil {
		t.Fatal(err)
	}
	d := f.drive
	top, err := d.List(ctx, d.Root())
	if err != nil || len(top) != 2 || !top[0].Dir || top[1].Size != 7 {
		t.Fatal(top, err)
	}
	in, err := d.List(ctx, top[0])
	if err != nil || len(in) != 1 || in[0].Size != int64(len(film)) || in[0].Mod.Unix() != 1796083200 {
		t.Fatal(in, err)
	}
	read := func(from, n int64) string {
		t.Helper()
		b, err := d.Open(ctx, in[0], from, n)
		if err != nil {
			t.Fatal(err)
		}
		defer b.Close()
		s, _ := io.ReadAll(b)
		return string(s)
	}
	if s := read(3, 4); s != "3456" {
		t.Error(s)
	}
	if read(0, 2); links != 1 {
		t.Error("a link is used again", links)
	}
	mu.Lock()
	links++ // the link has run out, and the second token
	shield = "other"
	mu.Unlock()
	if s := read(10, 3); s != "abc" {
		t.Error(s)
	}
	if shields != 3 {
		t.Error("second tokens:", shields)
	}

	// Many at once with an ended token: it is renewed once.
	x := d.(*xbase)
	x.mu.Lock()
	x.access = "ended"
	x.mu.Unlock()
	var wg sync.WaitGroup
	for range 6 {
		wg.Go(func() {
			if _, err := d.List(ctx, top[0]); err != nil {
				t.Error(err)
			}
		})
	}
	wg.Wait()
	if renewed != 1 {
		t.Error("renewed", renewed)
	}
	if again := Open(filepath.Dir(set.path)); again.secrets[host]["refresh"] != "r2" || again.secrets[host]["device"] != device {
		t.Error("the new token isn't kept", again.secrets)
	}
	if _, err := d.List(ctx, Item{ID: "nowhere", Dir: true}); !errors.Is(err, ErrGone) {
		t.Error(err)
	}
	mu.Lock()
	dead = true
	mu.Unlock()
	if err := d.Check(ctx); !errors.Is(err, drives.ErrSignIn) {
		t.Error(err)
	}
}

func TestXbaseCodeRunsOut(t *testing.T) {
	asked := 0
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked++
		w.WriteHeader(400)
		_, _ = io.WriteString(w, `{"error":"authorization_pending","error_code":4050}`)
	}))
	defer srv.Close()
	s := *xbaseSites["pikpak"]
	s.accounts = srv.URL
	tok, err := s.wait(context.Background(), "d", "c", 5*time.Millisecond, time.Millisecond)
	if tok != nil || err != nil || asked != 1 {
		t.Error(tok, err, asked)
	}
}
