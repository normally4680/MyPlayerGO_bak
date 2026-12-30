package clouddrive

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

func TestSigns(t *testing.T) {
	name, value := pan123Sign("/b/api/file/list/new", time.Unix(1766000000, 0), 1234567)
	if name != "943019342" || value != "1766000000-1234567-2434137867" {
		t.Error(name, value)
	}
	if s := tianyiSum(tianyiSecret, "AppKey="+tianyiKey+"&Operate=GET&RequestURI=/x.action&Timestamp=1766000000000"); s != "F07C0431D338F7B154414729F6F883711AC6650E" {
		t.Error(s)
	}
}

// all reads a part of f.
func readPart(t *testing.T, d Drive, f Item, from, n int64) string {
	t.Helper()
	b, err := d.Open(context.Background(), f, from, n)
	if err != nil {
		t.Fatal(err)
	}
	defer b.Close()
	s, _ := io.ReadAll(b)
	return string(s)
}

func TestTianyi(t *testing.T) {
	const film = "0123456789abcdefghij"
	var mu sync.Mutex
	asked, sessions, links, dead := 0, 0, 0, false
	was, poll := *tianyiAt, tianyiPoll
	defer func() { *tianyiAt, tianyiPoll = was, poll }()
	tianyiPoll = time.Millisecond
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		js := func(code int, v any) { w.WriteHeader(code); _ = json.NewEncoder(w).Encode(v) }
		q := r.URL.Query()
		if r.URL.Path == "/d" {
			if q.Get("n") != fmt.Sprint(links) || q.Get("x") != "1" {
				w.WriteHeader(403)
				return
			}
			http.Redirect(w, r, "/cdn", http.StatusFound)
			return
		}
		if r.URL.Path == "/cdn" {
			http.ServeContent(w, r, "", time.Time{}, strings.NewReader(film))
			return
		}
		if q.Get("clientType") != "FAMILY_TV" {
			t.Error(q)
		}
		if strings.HasPrefix(r.URL.Path, "/family/manage/") {
			if at := r.Header.Get("Timestamp"); r.Header.Get("AppSignature") != tianyiSum(tianyiSecret, "AppKey="+tianyiKey+"&Operate=GET&RequestURI="+r.URL.Path+"&Timestamp="+at) {
				t.Error("signature")
			}
		}
		switch r.URL.Path {
		case "/family/manage/getQrCodeUUID.action":
			js(200, map[string]any{"uuid": "https://example.invalid/page?paras=1"})
			return
		case "/family/manage/qrcodeLoginResult.action":
			if asked++; asked < 4 {
				js(400, map[string]any{"res_code": "QrCodeRollLoginFail", "res_message": "waiting"})
				return
			}
			js(200, map[string]any{"accessToken": "tok", "expiresIn": 2592000})
			return
		case "/family/manage/loginFamilyMerge.action":
			if dead || q.Get("e189AccessToken") != "tok" {
				js(400, map[string]any{"res_code": "OpenAccountQueryFailed", "res_message": "e189AccessToken=" + q.Get("e189AccessToken")})
				return
			}
			sessions++
			js(200, map[string]any{"res_code": 0, "res_message": "ok", "sessionKey": fmt.Sprint("k", sessions), "sessionSecret": "s"})
			return
		}
		key := fmt.Sprint("k", sessions)
		if r.Header.Get("SessionKey") != key || dead {
			js(400, map[string]any{"errorCode": "InvalidSessionKey", "errorMsg": "userSessionBO is null", "success": nil})
			return
		}
		if r.Header.Get("Signature") != tianyiSum("s", "SessionKey="+key+"&Operate=GET&RequestURI="+r.URL.Path+"&Date="+r.Header.Get("Date")) {
			t.Error("signature of the session")
		}
		switch r.URL.Path {
		case "/listFiles.action":
			switch q.Get("folderId") + "/" + q.Get("pageNum") {
			case "-11/1":
				folders := []any{}
				for i := range 130 {
					folders = append(folders, map[string]any{"id": 1000 + i, "name": fmt.Sprint("d", i), "lastOpTime": "2026-12-01 08:00:00"})
				}
				if q.Get("pageSize") == "1" {
					folders = folders[:1]
				}
				js(200, map[string]any{"res_code": 0, "fileListAO": map[string]any{"count": 131, "folderList": folders}})
			case "-11/2":
				js(200, map[string]any{"res_code": 0, "fileListAO": map[string]any{"count": 131, "fileList": []any{map[string]any{"id": "922337203685477580", "name": "film.mkv", "size": len(film), "lastOpTime": "Dec 1, 2026, 8:00:00\u202fAM"}}}})
			default:
				js(400, map[string]any{"res_code": "FileNotFound", "res_message": "no"})
			}
		case "/getFileDownloadUrl.action":
			links++
			js(200, map[string]any{"res_code": 0, "fileDownloadUrl": fmt.Sprintf("%s/d?n=%d&amp;x=1", srv.URL, links)})
		}
	}))
	defer srv.Close()
	tianyiAt.api = srv.URL

	ctx := context.Background()
	shown := []Code{}
	secret, err := SignInByCode(ctx, "tianyi", func(c Code) { shown = append(shown, c) })
	if err != nil || secret["token"] != "tok" || len(shown) != 1 {
		t.Fatal(secret, shown, err)
	}
	set, host := Open(t.TempDir()), drives.NewHost("tianyi")
	if err := set.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	f, _ := set.face(host)
	d := f.drive
	all, err := d.List(ctx, d.Root())
	if err != nil || len(all) != 131 || !all[0].Dir || all[0].ID != "1000" {
		t.Fatal(len(all), err)
	}
	it := all[130]
	if it.ID != "922337203685477580" || it.Dir || it.Size != int64(len(film)) || it.Mod.Unix() != 1796083200 || !it.Mod.Equal(all[0].Mod) {
		t.Fatal(it, all[0])
	}
	if s := readPart(t, d, it, 3, 4); s != "3456" {
		t.Error(s)
	}
	mu.Lock()
	links++ // the link has run out, the session too
	sessions++
	mu.Unlock()
	if s := readPart(t, d, it, 10, 3); s != "abc" {
		t.Error(s)
	}
	if _, err := d.List(ctx, Item{ID: "nowhere"}); !errors.Is(err, ErrGone) {
		t.Error(err)
	}
	mu.Lock()
	dead = true
	mu.Unlock()
	if err := d.Check(ctx); !errors.Is(err, drives.ErrSignIn) || strings.Contains(err.Error(), "tok") {
		t.Error(err)
	}
}

func TestPan123(t *testing.T) {
	for _, by := range []int{7, pan123WeChat} {
		t.Run(fmt.Sprint(by), func(t *testing.T) { testPan123(t, by) })
	}
}

func testPan123(t *testing.T, by int) {
	const film = "0123456789abcdefghij"
	var mu sync.Mutex
	codes, asked, links, dead := 0, 0, 0, false
	was, poll, wait := *pan123At, pan123Poll, pan123Pause
	defer func() { *pan123At, pan123Poll, pan123Pause = was, poll, wait }()
	pan123Poll, pan123Pause = time.Millisecond, time.Millisecond
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		defer mu.Unlock()
		js := func(code int, data any) {
			_ = json.NewEncoder(w).Encode(map[string]any{"code": code, "message": "ok", "data": data})
		}
		q := r.URL.Query()
		var in map[string]any
		if r.Method == http.MethodPost {
			_ = json.NewDecoder(r.Body).Decode(&in)
		}
		switch r.URL.Path {
		case "/login/user/qr-code/generate":
			codes++
			js(0, map[string]any{"uniID": fmt.Sprint("u", codes), "url": "https://example.invalid/scan.html"})
			return
		case "/login/user/qr-code/result":
			asked++
			switch {
			case q.Get("uniID") == "u1" && asked < 3:
				js(0, map[string]any{"loginStatus": 0})
			case q.Get("uniID") == "u1":
				js(0, map[string]any{"loginStatus": 4})
			case asked < 7:
				js(0, map[string]any{"loginStatus": 1, "scanPlatform": by})
			case by == pan123WeChat:
				js(0, map[string]any{"loginStatus": 3, "scanPlatform": by})
			default:
				js(200, map[string]any{"login_type": by, "token": "tok"})
			}
			return
		case "/login/user/qr-code/wx_code":
			js(0, map[string]any{"wxCode": "wx-" + in["uniID"].(string)})
			return
		case "/login/user/sign_in":
			if in["wechat_code"] != "wx-u2" || in["type"] != 4.0 {
				t.Error(in)
			}
			js(200, map[string]any{"token": "tok"})
			return
		case "/d":
			if q.Get("n") != fmt.Sprint(links) {
				w.WriteHeader(403)
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"code": 0, "data": map[string]any{"redirect_url": fmt.Sprint(srv.URL, "/cdn?n=", links)}})
			return
		case "/cdn":
			if q.Get("n") != fmt.Sprint(links) || r.Referer() != "https://web.example.invalid/" {
				w.WriteHeader(403)
				return
			}
			http.ServeContent(w, r, "", time.Time{}, strings.NewReader(film))
			return
		}
		if r.Header.Get("Authorization") != "Bearer tok" || dead {
			js(401, nil)
			return
		}
		if name, value := pan123Sign(r.URL.Path, time.Now(), 0); q.Get(name) == "" {
			if name, _ := pan123Sign(r.URL.Path, time.Now().Add(-time.Minute), 0); q.Get(name) == "" {
				t.Error("no signature", value, q)
			}
		}
		switch r.URL.Path {
		case "/b/api/user/info":
			js(0, map[string]any{"UID": 1})
		case "/b/api/file/list/new":
			switch q.Get("parentFileId") + "/" + q.Get("Page") {
			case "0/1":
				js(0, map[string]any{"Next": "7", "InfoList": []any{map[string]any{"FileId": 1, "FileName": "影片", "Type": 1}}})
			case "0/2":
				js(0, map[string]any{"Next": "-1", "InfoList": []any{map[string]any{"FileId": 22, "FileName": "film.mkv", "Size": len(film), "Etag": "e", "S3KeyFlag": "1-0", "UpdateAt": "2026-12-01T08:00:00+08:00"}}})
			default:
				js(5066, nil)
			}
		case "/b/api/file/download_info":
			if in["fileId"] != 22.0 || in["etag"] != "e" || in["s3keyFlag"] != "1-0" || in["fileName"] != "film.mkv" || in["size"] != float64(len(film)) {
				t.Error(in)
			}
			links++
			js(0, map[string]any{"DownloadUrl": "https://web.example.invalid/x?params=" + base64.StdEncoding.EncodeToString([]byte(fmt.Sprint(srv.URL, "/d?n=", links)))})
		}
	}))
	defer srv.Close()
	pan123At.api, pan123At.login = srv.URL+"/b/api", srv.URL+"/login"

	ctx := context.Background()
	shown := []Code{}
	secret, err := SignInByCode(ctx, "pan123", func(c Code) { shown = append(shown, c) })
	if err != nil || secret["token"] != "tok" || len(shown) != 3 || !shown[2].Scanned || shown[2].Text != "https://example.invalid/scan.html?env=production&uniID=u2&source=123pan&type=login" {
		t.Fatal(secret, shown, err)
	}
	set, host := Open(t.TempDir()), drives.NewHost("pan123")
	if err := set.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	f, _ := set.face(host)
	d := f.drive
	all, err := d.List(ctx, d.Root())
	if err != nil || len(all) != 2 || !all[0].Dir || all[1].Dir || all[1].Mod.Unix() != 1796083200 {
		t.Fatal(all, err)
	}
	if s := readPart(t, d, all[1], 3, 4); s != "3456" {
		t.Error(s)
	}
	if readPart(t, d, all[1], 0, 2); links != 1 {
		t.Error("a link is used again", links)
	}
	mu.Lock()
	links++ // the link has run out
	mu.Unlock()
	if s := readPart(t, d, all[1], 10, 3); s != "abc" {
		t.Error(s)
	}
	mu.Lock()
	dead = true
	mu.Unlock()
	if err := d.Check(ctx); !errors.Is(err, drives.ErrSignIn) {
		t.Error(err)
	}
}
