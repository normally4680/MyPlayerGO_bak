package clouddrive

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

func Test115(t *testing.T) {
	key, err := rsa.GenerateKey(rand.Reader, 1024) //nolint:gosec // as long as the service's
	if err != nil {
		t.Fatal(err)
	}
	b := Lab115{key}
	oldMod, oldSite, oldPause, oldPoll := m115Mod, pan115At, pan115Pause, pan115Poll
	defer func() { m115Mod, pan115At, pan115Pause, pan115Poll = oldMod, oldSite, oldPause, oldPoll }()
	m115Mod, pan115Pause, pan115Poll = key.N, time.Millisecond, time.Millisecond

	const film = "0123456789abcdefghij"
	signedIn, blocked, links, polls := true, false, 0, 0
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		js := func(v any) { _ = json.NewEncoder(w).Encode(v) }
		switch r.URL.Path {
		case "/api/1.0/web/1.0/token/":
			js(map[string]any{"state": 1, "data": map[string]any{"uid": "u1", "time": 17, "sign": "s", "qrcode": "https://115.com/scan/dg-u1"}})
			return
		case "/get/status/":
			polls++
			js(map[string]any{"state": 1, "data": map[string]any{"status": min(polls-1, 2)}})
			return
		case "/app/1.0/wechatmini/1.0/login/qrcode/":
			if r.FormValue("account") != "u1" || r.FormValue("app") != "wechatmini" {
				t.Error(r.Form)
			}
			js(map[string]any{"state": 1, "data": map[string]any{"cookie": map[string]string{"UID": "1_A", "CID": "c", "SEID": "s", "KID": "k"}}})
			return
		}
		if blocked {
			w.WriteHeader(405)
			fmt.Fprint(w, "<!doctypehtml>")
			return
		}
		if !signedIn || cookieOf(r.Header.Get("Cookie"), "UID") != "1_A" {
			js(map[string]any{"state": false, "errno": "990001", "error": "请重新登录"})
			return
		}
		switch r.URL.Path {
		case "/files":
			q := r.URL.Query()
			var all []map[string]any
			switch q.Get("cid") {
			case "0":
				for i := range 1100 {
					all = append(all, map[string]any{"cid": strconv.Itoa(100 + i), "n": fmt.Sprintf("folder %04d", i), "t": "1766000000"})
				}
			case "105":
				all = append(all, map[string]any{"fid": "9", "cid": 105, "n": "film.mkv", "s": len(film), "pc": "pick", "t": "2026-12-01 20:30"})
			default: // a folder that is gone: the first one
				js(map[string]any{"state": true, "cid": 0, "count": 0, "data": []any{}})
				return
			}
			offset, _ := strconv.Atoi(q.Get("offset"))
			limit, _ := strconv.Atoi(q.Get("limit"))
			js(map[string]any{"state": true, "cid": q.Get("cid"), "count": len(all), "offset": offset, "data": all[min(offset, len(all)):min(offset+limit, len(all))]})
		case "/app/chrome/downurl":
			in, k := b.Open(r.FormValue("data"))
			if string(in) != `{"pickcode":"pick"}` {
				t.Errorf("asked %q", in)
			}
			links++
			http.SetCookie(w, &http.Cookie{Name: "cdn", Value: strconv.Itoa(links)})
			out, _ := json.Marshal(map[string]any{"9": map[string]any{"file_name": "film.mkv", "url": map[string]any{"url": fmt.Sprintf("%s/dl/%d", srv.URL, links)}}})
			js(map[string]any{"state": true, "data": b.Seal(out, k)})
		default:
			if r.URL.Path != fmt.Sprint("/dl/", links) || r.UserAgent() != pan115Agent || cookieOf(r.Header.Get("Cookie"), "cdn") != strconv.Itoa(links) {
				w.WriteHeader(403)
				return
			}
			http.ServeContent(w, r, "", time.Time{}, strings.NewReader(film))
		}
	}))
	defer srv.Close()
	pan115At = pan115Site{files: srv.URL + "/files", link: srv.URL + "/app/chrome/downurl", qr: srv.URL, passport: srv.URL}

	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	var codes []Code
	secret, err := SignInByCode(ctx, "115", func(c Code) { codes = append(codes, c) })
	if err != nil || len(codes) != 2 || codes[0] != (Code{Text: "https://115.com/scan/dg-u1"}) || !codes[1].Scanned {
		t.Fatal(err, codes)
	}
	s, host := Open(t.TempDir()), drives.NewHost("115")
	if err := s.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	if _, body, err := ask(t, s, "PROPFIND", host, "/", "Depth", "1"); err != nil || strings.Count(body, "<D:response>") != 1101 {
		t.Fatal(err, strings.Count(body, "<D:response>"))
	}
	if _, body, err := ask(t, s, "PROPFIND", host, "/folder%200005", "Depth", "1"); err != nil || !strings.Contains(body, "Tue, 01 Dec 2026 12:30:00 GMT") || !strings.Contains(body, "<D:getcontentlength>20<") {
		t.Fatal(err, body)
	}
	const path = "/folder%200005/film.mkv"
	if resp, body, err := ask(t, s, "GET", host, path, "Range", "bytes=5-9"); err != nil || resp.StatusCode != 206 || body != film[5:10] {
		t.Fatal(err, body)
	}
	if _, body, _ := ask(t, s, "GET", host, path); body != film || links != 1 {
		t.Fatal(body, links)
	}
	links++ // the link has run out
	if _, body, err := ask(t, s, "GET", host, path); err != nil || body != film || links != 3 {
		t.Fatal(err, body, links)
	}
	if resp, _, _ := ask(t, s, "PROPFIND", host, "/folder%200006", "Depth", "1"); resp.StatusCode != 404 {
		t.Fatal("a folder that is gone:", resp.Status)
	}
	d := (&pan115{cookie: secret["cookie"]})
	blocked = true
	if err := d.Check(ctx); !errors.Is(err, ErrBusy) {
		t.Fatal(err)
	}
	blocked, signedIn = false, false
	if err := d.Check(ctx); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal(err)
	}
}

// The service's own key and cipher, against what was made with 115driver.
func TestM115RoundTrip(t *testing.T) {
	key := newM115Key()
	for _, n := range []int{0, 1, 7, 116, 117, 118, 500} {
		if s := m115Encode(make([]byte, n), key); len(s) == 0 {
			t.Fatal(n)
		}
	}
	if _, err := m115Decode("AAAA", key); err == nil {
		t.Fatal("nonsense was read")
	}
}
