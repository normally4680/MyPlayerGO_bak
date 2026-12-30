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

func TestAliyun(t *testing.T) {
	film := strings.Repeat("0123456789abcdef", 1<<16) // 1 MB
	var mu sync.Mutex
	codes, asked, links, live, refused, renewed, dead := 0, 0, 0, 0, 0, 0, false
	n := 1
	was, poll, lg, kg, again := *aliyunAt, aliyunPoll, aliyunListGap, aliyunLinkGap, aliyunAgain
	defer func() {
		*aliyunAt, aliyunPoll, aliyunListGap, aliyunLinkGap, aliyunAgain = was, poll, lg, kg, again
	}()
	aliyunPoll, aliyunListGap, aliyunLinkGap, aliyunAgain = time.Millisecond, 0, 0, 20*time.Millisecond
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		js := func(code int, v any) { w.WriteHeader(code); _ = json.NewEncoder(w).Encode(v) }
		q := r.URL.Query()
		if r.URL.Path == "/dl" {
			mu.Lock()
			good, full := q.Get("n") == fmt.Sprint(links), live >= 1
			if good && !full {
				live++
			} else if full {
				refused++
			}
			mu.Unlock()
			switch {
			case !good:
				w.WriteHeader(403)
				_, _ = io.WriteString(w, "<Error><Code>AccessDenied</Code><Message>Request has expired.</Message></Error>")
				return
			case full:
				w.WriteHeader(403)
				_, _ = io.WriteString(w, "<Error><Code>RequestDeniedByCallback</Code><Message>ExceedMaxConcurrency</Message></Error>")
				return
			}
			defer func() { mu.Lock(); live--; mu.Unlock() }()
			var from, to int
			_, _ = fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-%d", &from, &to)
			w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", from, to, len(film)))
			w.WriteHeader(206)
			for from <= to { // slowly: it stays open
				k := min(from+4096, to+1)
				if _, err := io.WriteString(w, film[from:k]); err != nil {
					return
				}
				from = k
				w.(http.Flusher).Flush()
				select {
				case <-r.Context().Done():
					return
				case <-time.After(2 * time.Millisecond):
				}
			}
			return
		}
		mu.Lock()
		defer mu.Unlock()
		tokens := func() map[string]any {
			return map[string]any{"access_token": fmt.Sprint("a", n), "refresh_token": fmt.Sprint("r", n)}
		}
		switch r.URL.Path {
		case "/alicloud/requests":
			codes++
			if q.Get("driver_txt") != "alicloud_qr" || q.Get("server_use") != "true" {
				t.Error(q)
			}
			http.SetCookie(w, &http.Cookie{Name: "driver_txt", Value: "alicloud_qr"})
			js(200, map[string]any{"text": "https://example.invalid/picture", "sid": fmt.Sprint("s", codes)})
			return
		case "/alicloud/callback":
			if _, err := r.Cookie("driver_txt"); err != nil {
				js(401, map[string]any{"text": "No Cookies"})
				return
			}
			switch asked++; {
			case q.Get("code") == "s1" && asked == 1:
				js(403, map[string]any{"text": "WaitLogin"})
			case q.Get("code") == "s1":
				js(403, map[string]any{"text": "QRCodeExpired"})
			case asked < 6:
				js(403, map[string]any{"text": "ScanSuccess"})
			default:
				js(200, tokens())
			}
			return
		case "/alicloud/renewapi":
			if dead || q.Get("refresh_ui") != fmt.Sprint("r", n) {
				js(500, map[string]any{"text": "invalid refresh_token"})
				return
			}
			n++
			renewed++
			js(200, tokens())
			return
		}
		if r.Header.Get("Authorization") != fmt.Sprint("Bearer a", n) || dead {
			js(401, map[string]any{"code": "AccessTokenExpired", "message": "no"})
			return
		}
		var in map[string]any
		_ = json.NewDecoder(r.Body).Decode(&in)
		if r.URL.Path != "/adrive/v1.0/user/getDriveInfo" && in["drive_id"] != "res" {
			t.Error("another space", in)
		}
		switch r.URL.Path {
		case "/adrive/v1.0/user/getDriveInfo":
			js(200, map[string]any{"user_id": "u", "default_drive_id": "def", "resource_drive_id": "res", "backup_drive_id": "def"})
		case "/adrive/v1.0/openFile/list":
			switch fmt.Sprint(in["parent_file_id"], "/", in["marker"]) {
			case "root/":
				js(200, map[string]any{"next_marker": "m", "items": []any{map[string]any{"file_id": "D1", "name": "影片", "type": "folder"}}})
			case "root/m":
				js(200, map[string]any{"next_marker": "", "items": []any{map[string]any{"file_id": "F1", "name": "film.mkv", "type": "file", "size": len(film), "updated_at": "2026-12-01T00:00:00.000Z"}}})
			default:
				js(404, map[string]any{"code": "NotFound.File", "message": "no"})
			}
		case "/adrive/v1.0/openFile/getDownloadUrl":
			links++
			js(200, map[string]any{"url": fmt.Sprintf("%s/dl?n=%d", srv.URL, links)})
		}
	}))
	defer srv.Close()
	aliyunAt.api, aliyunAt.tokens = srv.URL, srv.URL

	ctx := context.Background()
	shown := []Code{}
	secret, err := SignInByCode(ctx, "aliyun", func(c Code) { shown = append(shown, c) })
	if err != nil || secret["refresh"] != "r1" || len(shown) != 3 || !shown[2].Scanned || shown[2].Text != "https://www.aliyundrive.com/o/oauth/authorize?sid=s2" {
		t.Fatal(secret, shown, err)
	}
	set, host := Open(t.TempDir()), drives.NewHost("aliyun")
	if err := set.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	f, _ := set.face(host)
	d := f.drive
	all, err := d.List(ctx, d.Root())
	if err != nil || len(all) != 2 || !all[0].Dir || all[1].Dir || all[1].Mod.Unix() != 1796083200 {
		t.Fatal(all, err)
	}
	it := all[1]
	if s := readPart(t, d, it, 3, 4); s != film[3:7] {
		t.Error(s)
	}

	// One connection is all the account gets: the older one makes room.
	first, err := d.Open(ctx, it, 0, it.Size)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := io.ReadFull(first, make([]byte, 100)); err != nil {
		t.Fatal(err)
	}
	if s := readPart(t, d, it, 500, 40); s != film[500:540] {
		t.Error(s)
	}
	if _, err := io.ReadAll(first); err == nil {
		t.Error("both were open")
	}
	_ = first.Close()
	if refused == 0 || links != 1 {
		t.Error("refused", refused, "links", links)
	}
	if n := len(d.(*aliyun).live); n != 0 {
		t.Error("still counted:", n)
	}

	mu.Lock()
	links++ // the link has run out, the token too
	mu.Unlock()
	d.(*aliyun).now.Lock()
	d.(*aliyun).access = "old"
	d.(*aliyun).now.Unlock()
	if s := readPart(t, d, it, 10, 3); s != film[10:13] {
		t.Error(s)
	}
	if again := Open(filepath.Dir(set.path)); renewed != 1 || again.secrets[host]["refresh"] != "r2" {
		t.Error("the new token isn't kept", renewed, again.secrets)
	}
	if _, err := d.List(ctx, Item{ID: "nowhere"}); !errors.Is(err, ErrGone) {
		t.Error(err)
	}
	mu.Lock()
	dead = true
	mu.Unlock()
	if err := d.Check(ctx); !errors.Is(err, drives.ErrSignIn) {
		t.Error(err)
	}
}
