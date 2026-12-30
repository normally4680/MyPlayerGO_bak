package clouddrive

import (
	"context"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// fake is 夸克's service: a code that is scanned, folders, links that run out.
type fake struct {
	*httptest.Server
	mu      sync.Mutex
	session string // the cookie that counts, "" when the sign-in has ended
	codes   int
	polls   int
	links   int
	lists   int
	good    int // the link that works
	files   map[string][]map[string]any
	content string
}

const filmSize = 1000

func newFake(t *testing.T) *fake {
	f := &fake{session: "s1", files: map[string][]map[string]any{}}
	var b strings.Builder
	for i := 0; b.Len() < filmSize; i++ {
		b.WriteString(strconv.Itoa(i) + ",")
	}
	f.content = b.String()[:filmSize]
	for i := range 130 {
		f.files["0"] = append(f.files["0"], map[string]any{"fid": fmt.Sprint("d", i), "file_name": fmt.Sprintf("文件夹 %03d", i), "file": false, "updated_at": 1766000000000})
	}
	f.files["d5"] = []map[string]any{
		{"fid": "v1", "file_name": "Tom &amp; Jerry 100%.mkv", "file": true, "size": filmSize, "updated_at": 1766000000000},
		{"fid": "v2", "file_name": "a/b.mkv", "file": true, "size": 0, "updated_at": 1766000000000},
	}
	f.Server = httptest.NewServer(http.HandlerFunc(f.serve))
	t.Cleanup(f.Close)
	old := *quarkSites["quark"]
	s := quarkSites["quark"]
	s.api, s.uop, s.account = f.URL+"/1/clouddrive", f.URL, f.URL+"/account/info"
	poll := quarkPoll
	quarkPoll = 10 * time.Millisecond
	t.Cleanup(func() { *s = old; quarkPoll = poll })
	return f
}

func (f *fake) serve(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	js := func(code int, v any) { w.WriteHeader(code); _ = json.NewEncoder(w).Encode(v) }
	members := func(status int, m map[string]any) {
		js(200, map[string]any{"status": status, "message": "", "data": map[string]any{"members": m}})
	}
	switch r.URL.Path {
	case "/cas/ajax/getTokenForQrcodeLogin":
		f.codes++
		members(quarkOK, map[string]any{"token": fmt.Sprint("code", f.codes)})
		return
	case "/cas/ajax/getServiceTicketByQrcodeToken":
		f.polls++
		switch {
		case r.URL.Query().Get("token") == "code1" && f.polls > 2:
			members(quarkExpired, nil)
		case r.URL.Query().Get("token") == "code2" && f.polls > 5:
			members(quarkOK, map[string]any{"service_ticket": "ticket"})
		default:
			members(quarkWaiting, nil)
		}
		return
	case "/account/info":
		if r.URL.Query().Get("st") == "ticket" {
			http.SetCookie(w, &http.Cookie{Name: quarkSession, Value: f.session, Path: "/"})
			http.SetCookie(w, &http.Cookie{Name: "other", Value: "1", Path: "/"})
		}
		js(200, map[string]any{"success": true})
		return
	}
	if f.session == "" || cookieOf(r.Header.Get("Cookie"), quarkSession) != f.session {
		js(401, map[string]any{"status": 401, "code": 31001, "message": "require login [guest]"})
		return
	}
	switch strings.TrimPrefix(r.URL.Path, "/1/clouddrive") {
	case "/config":
		http.SetCookie(w, &http.Cookie{Name: quarkShort, Value: "short"})
		js(200, map[string]any{"status": 200, "code": 0})
	case "/file/sort":
		f.lists++
		all := f.files[r.URL.Query().Get("pdir_fid")]
		page, _ := strconv.Atoi(r.URL.Query().Get("_page"))
		size, _ := strconv.Atoi(r.URL.Query().Get("_size"))
		part := all[min((page-1)*size, len(all)):min(page*size, len(all))]
		js(200, map[string]any{"status": 200, "code": 0, "data": map[string]any{"list": part}, "metadata": map[string]any{"_total": len(all)}})
	case "/file/download":
		f.links++
		f.good = f.links
		js(200, map[string]any{"status": 200, "code": 0, "data": []any{map[string]any{"download_url": fmt.Sprintf("%s/dl/%d", f.URL, f.links)}}})
	default:
		if n, _ := strconv.Atoi(strings.TrimPrefix(r.URL.Path, "/dl/")); n == 0 || n != f.good || !strings.Contains(r.UserAgent(), "quark-cloud-drive") {
			w.WriteHeader(403)
			return
		}
		http.ServeContent(w, r, "", time.Time{}, strings.NewReader(f.content))
	}
}

func ask(t *testing.T, s *Set, method, host, path string, h ...string) (*http.Response, string, error) {
	t.Helper()
	r, err := http.NewRequest(method, "http://"+host+drives.DavPath(host)+path, nil)
	if err != nil {
		t.Fatal(err)
	}
	for i := 0; i < len(h); i += 2 {
		r.Header.Set(h[i], h[i+1])
	}
	resp, err := s.RoundTrip(r)
	if err != nil {
		return nil, "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(resp.Body)
	return resp, string(b), err
}

func TestQuark(t *testing.T) {
	f := newFake(t)
	dir := t.TempDir()
	s := Open(dir)
	host := drives.NewHost("quark")
	if _, _, err := ask(t, s, "PROPFIND", host, "/", "Depth", "1"); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal("not signed in:", err)
	}

	// The first code runs out, the second is confirmed.
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	var codes []string
	secret, err := SignInByCode(ctx, "quark", func(c Code) { codes = append(codes, c.Text) })
	if err != nil || len(codes) != 2 || !strings.Contains(codes[1], "token=code2") || !strings.HasPrefix(codes[0], "https://su.quark.cn/4_eMHBJ?") {
		t.Fatal(err, codes)
	}
	if err := s.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}

	// Two pages of folders.
	resp, body, err := ask(t, s, "PROPFIND", host, "/", "Depth", "1")
	if err != nil || resp.StatusCode != 207 || strings.Count(body, "<D:response>") != 131 || strings.Count(body, "<D:collection/>") != 131 {
		t.Fatal(err, strings.Count(body, "<D:response>"))
	}
	if err := xml.Unmarshal([]byte(body), new(struct{})); err != nil {
		t.Fatal(err)
	}
	if _, body, _ = ask(t, s, "PROPFIND", host, "/"+"%E6%96%87%E4%BB%B6%E5%A4%B9%20005", "Depth", "1"); !strings.Contains(body, "Tom &amp; Jerry 100%.mkv") || !strings.Contains(body, "Tom%20&amp;%20Jerry%20100%25.mkv") || !strings.Contains(body, "a／b.mkv") {
		t.Fatal(body)
	}

	// A file by its path alone, as after a new start of the app.
	s = Open(dir)
	film := "/%E6%96%87%E4%BB%B6%E5%A4%B9%20005/Tom%20&%20Jerry%20100%25.mkv"
	resp, body, err = ask(t, s, "GET", host, film, "Range", "bytes=10-19")
	if err != nil || resp.StatusCode != 206 || body != f.content[10:20] || resp.Header.Get("Content-Range") != "bytes 10-19/1000" {
		t.Fatal(err, resp, body)
	}
	if _, body, _ = ask(t, s, "GET", host, film, "Range", "bytes=-5"); body != f.content[filmSize-5:] {
		t.Fatal(body)
	}
	if _, body, _ = ask(t, s, "GET", host, film); body != f.content {
		t.Fatal(len(body))
	}
	if resp, _, _ = ask(t, s, "GET", host, film, "Range", "bytes=1000-"); resp.StatusCode != 416 {
		t.Fatal(resp.Status)
	}
	if resp, body, _ = ask(t, s, "HEAD", host, film); resp.ContentLength != filmSize || body != "" {
		t.Fatal(resp.ContentLength)
	}
	if f.links != 1 {
		t.Fatalf("%d links for one film", f.links)
	}

	// The link runs out: a new one, without a word.
	f.mu.Lock()
	f.good = 0
	f.mu.Unlock()
	if _, body, err = ask(t, s, "GET", host, film, "Range", "bytes=500-"); err != nil || body != f.content[500:] || f.links != 2 {
		t.Fatal(err, f.links)
	}

	if resp, _, _ = ask(t, s, "GET", host, "/nothing.mkv"); resp.StatusCode != 404 {
		t.Fatal(resp.Status)
	}
	if resp, _, _ = ask(t, s, "PUT", host, "/new.txt"); resp.StatusCode != 403 {
		t.Fatal(resp.Status)
	}

	// Only for the owner, and with what the drive renewed.
	st, err := os.Stat(filepath.Join(dir, "signins.json"))
	if err != nil || runtime.GOOS != "windows" && st.Mode().Perm() != 0o600 {
		t.Fatal(st, err)
	}
	if b, _ := os.ReadFile(filepath.Join(dir, "signins.json")); !strings.Contains(string(b), quarkShort+"=short") {
		t.Fatal("the renewed cookie wasn't kept")
	}

	// The sign-in ends.
	f.mu.Lock()
	f.session = "s2"
	f.mu.Unlock()
	s = Open(dir)
	if _, _, err = ask(t, s, "PROPFIND", host, "/", "Depth", "0"); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal(err)
	}
	if err := s.SignIn(ctx, host, Secret{"cookie": quarkSession + "=old"}); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal(err)
	}
	// On the drive's page.
	if _, err = SignInByTicket(ctx, "quark", "wrong"); !errors.Is(err, drives.ErrSignIn) {
		t.Fatal(err)
	}
	if secret, err = SignInByTicket(ctx, "quark", "ticket"); err != nil {
		t.Fatal(err)
	}
	if err := s.SignIn(ctx, host, secret); err != nil {
		t.Fatal(err)
	}
	if _, _, err = ask(t, s, "PROPFIND", host, "/", "Depth", "0"); err != nil {
		t.Fatal(err)
	}
	s.Remove(host)
	if b, _ := os.ReadFile(filepath.Join(dir, "signins.json")); string(b) != "{}" {
		t.Fatal(string(b))
	}
}

// A file put on the drive anew under the same name has another number.
func TestFileWasReplaced(t *testing.T) {
	f := newFake(t)
	s := Open(t.TempDir())
	host := drives.NewHost("quark")
	if err := s.SignIn(context.Background(), host, Secret{"cookie": quarkSession + "=s1"}); err != nil {
		t.Fatal(err)
	}
	const film = "/%E6%96%87%E4%BB%B6%E5%A4%B9%20005/"
	if _, _, err := ask(t, s, "PROPFIND", host, film, "Depth", "1"); err != nil {
		t.Fatal(err)
	}
	f.mu.Lock()
	f.files["d5"] = append(f.files["d5"], map[string]any{"fid": "v3", "file_name": "new.mkv", "file": true, "size": filmSize})
	f.mu.Unlock()
	time.Sleep(10 * time.Millisecond)
	fc, _ := s.face(host)
	fc.mu.Lock()
	for p, l := range fc.dirs {
		l.at = time.Now().Add(-time.Minute)
		fc.dirs[p] = l
	}
	fc.mu.Unlock()
	if resp, _, err := ask(t, s, "GET", host, film+"new.mkv"); err != nil || resp.StatusCode != 200 {
		t.Fatal(err, resp)
	}
}

func TestUnknownKind(t *testing.T) {
	s := Open(t.TempDir())
	if _, _, err := ask(t, s, "PROPFIND", drives.NewHost("mega"), "/"); !errors.Is(err, drives.ErrNoProgram) {
		t.Fatal(err)
	}
	if _, err := SignInByTicket(context.Background(), "mega", "x"); err == nil {
		t.Fatal("a sign-in out of nothing")
	}
	if _, err := SignInPage(context.Background(), "mega"); err == nil {
		t.Fatal("a page out of nothing")
	}
}

func TestCookies(t *testing.T) {
	if c := withCookie("a=1; b=2=3; c=", "b", "x"); c != "a=1; c=; b=x" || cookieOf(c, "b") != "x" || cookieOf("a=1; b=2=3", "b") != "2=3" {
		t.Fatal(c)
	}
}
