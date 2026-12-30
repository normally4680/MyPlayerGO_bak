// drivelab pretends to be the cloud drives of the app on this computer: their sign-in with
// a code and on a page, folders, links that are bound to cookie and program and
// run out. What lies on the "drive" is a folder of the lab.
//
//	ios/testlab/lab.sh start drives
//
// /control?confirm=0          a code isn't confirmed by itself after 4 s
// /control?life=5s            links live 5 s
// /control?cut=1              all connections break now
// /control?out=1              everybody is signed out
// /control?rate=20            MB/s of a connection
// /stats                      what was asked since the last time
package main

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"flag"
	"fmt"
	"hash/fnv"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

const page = `<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>登录</title>
<style>body{font:17px -apple-system;margin:32px 24px}input,button{font:inherit;width:100%%;box-sizing:border-box;padding:14px;margin:8px 0;border-radius:12px;border:1px solid #ccc}button{background:#1f6bff;color:#fff;border:0}</style></head>
<body><h2>%s</h2><input id="phone" type="tel" placeholder="手机号"><button id="go">登录</button>
<script>parent.postMessage({evType:'PAGE_LOAD'},'*');document.getElementById('go').onclick=()=>parent.postMessage('%s','*')</script></body></html>`

func id() string { var b [16]byte; _, _ = rand.Read(b[:]); return hex.EncodeToString(b[:]) }

type lab struct {
	dir string

	mu      sync.Mutex
	session map[string]bool
	codes   map[string]time.Time
	tickets map[string]bool
	links   map[string]link
	confirm bool
	life    time.Duration
	rate    float64
	epoch   int
	stats   map[string]int64
	live    int64
	ali     int // 阿里 has one connection for everybody
	key     *rsa.PrivateKey
}

type link struct {
	path string
	at   time.Time
}

func main() {
	addr := flag.String("addr", "127.0.0.1:18099", "")
	dir := flag.String("dir", ".", "")
	flag.Parse()
	if !strings.HasPrefix(*addr, "127.0.0.1:") {
		log.Fatal("only on this computer")
	}
	l := &lab{dir: *dir, session: map[string]bool{}, codes: map[string]time.Time{}, tickets: map[string]bool{}, links: map[string]link{}, confirm: true, rate: 60, stats: map[string]int64{}}
	l.key, _ = rsa.GenerateKey(rand.Reader, 1024) //nolint:gosec // as long as 115's
	log.Fatal(http.ListenAndServe(*addr, l))
}

func cookie(r *http.Request) string {
	if c, err := r.Cookie("__pus"); err == nil {
		return c.Value
	}
	return ""
}

func (l *lab) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	js := func(code int, v any) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(code)
		_ = json.NewEncoder(w).Encode(v)
	}
	count := func(what string, n int64) { l.mu.Lock(); l.stats[what] += n; l.mu.Unlock() }
	members := func(status int, m map[string]any) {
		js(200, map[string]any{"status": status, "data": map[string]any{"members": m}})
	}
	switch r.URL.Path {
	case "/control":
		l.control(r)
		return
	case "/stats":
		l.mu.Lock()
		s := l.stats
		l.stats = map[string]int64{}
		l.mu.Unlock()
		js(200, s)
		return
	}
	kind, path, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, "/"), "/")
	if kind == "baidu" {
		l.baidu(w, r, "/"+path, js, count)
		return
	}
	if kind == "thunder" || kind == "pikpak" {
		l.xbase(w, r, kind, "/"+path, js, count)
		return
	}
	if more := map[string]func(*call){"115": l.p115, "tianyi": l.tianyi, "pan123": l.p123, "aliyun": l.aliyun}[kind]; more != nil {
		more(&call{w: w, r: r, path: "/" + path, home: "http://" + r.Host + "/" + kind, js: js, count: count})
		return
	}
	agent := kind + "-cloud-drive"
	switch path = "/" + path; path {
	case "/cas/ajax/getTokenForQrcodeLogin":
		t := id()
		l.mu.Lock()
		l.codes[t] = time.Now()
		l.mu.Unlock()
		members(2000000, map[string]any{"token": t})
	case "/cas/ajax/getServiceTicketByQrcodeToken":
		l.mu.Lock()
		at, ok := l.codes[r.URL.Query().Get("token")]
		yes := l.confirm && time.Since(at) > 4*time.Second
		l.mu.Unlock()
		switch {
		case !ok || time.Since(at) > 5*time.Minute:
			members(50004002, nil)
		case yes:
			members(2000000, map[string]any{"service_ticket": l.ticket()})
		default:
			members(50004001, nil)
		}
	case "/login":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		fmt.Fprintf(w, page, map[string]string{"quark": "夸克网盘", "uc": "UC 网盘"}[kind], l.ticket())
	case "/account/info":
		t := r.URL.Query().Get("st")
		l.mu.Lock()
		ok := l.tickets[t]
		delete(l.tickets, t)
		s := id()
		if ok {
			l.session[s] = true
		}
		l.mu.Unlock()
		if ok {
			http.SetCookie(w, &http.Cookie{Name: "__pus", Value: s, Path: "/"})
		}
		js(200, map[string]any{"success": ok})
	default:
		l.mu.Lock()
		in := l.session[cookie(r)]
		l.mu.Unlock()
		if !in {
			js(401, map[string]any{"status": 401, "code": 31001, "message": "require login [guest]"})
			return
		}
		switch path {
		case "/1/clouddrive/config":
			http.SetCookie(w, &http.Cookie{Name: "__puus", Value: id()})
			js(200, map[string]any{"status": 200, "code": 0})
		case "/1/clouddrive/file/sort":
			count("folders", 1)
			log.Print("folder ", l.path(r.URL.Query().Get("pdir_fid")))
			l.folder(w, r, js)
		case "/1/clouddrive/file/download":
			count("links", 1)
			var in struct {
				Fids []string `json:"fids"`
			}
			_ = json.NewDecoder(r.Body).Decode(&in)
			if !strings.Contains(r.UserAgent(), agent) || len(in.Fids) == 0 {
				js(400, map[string]any{"status": 400, "code": 23018, "message": "download file size limit"})
				return
			}
			t := id()
			l.mu.Lock()
			l.links[t] = link{l.path(in.Fids[0]), time.Now()}
			l.mu.Unlock()
			js(200, map[string]any{"status": 200, "code": 0, "data": []any{map[string]any{"download_url": "http://" + r.Host + "/" + kind + "/dl/" + t}}})
		default:
			l.file(w, r, strings.TrimPrefix(path, "/dl/"), agent, count)
		}
	}
}

func (l *lab) ticket() string {
	t := id()
	l.mu.Lock()
	l.tickets[t] = true
	l.mu.Unlock()
	return t
}

func (l *lab) control(r *http.Request) {
	q := r.URL.Query()
	l.mu.Lock()
	defer l.mu.Unlock()
	if v := q.Get("confirm"); v != "" {
		l.confirm = v != "0"
	}
	if v := q.Get("life"); v != "" {
		l.life, _ = time.ParseDuration(v)
	}
	if v, err := strconv.ParseFloat(q.Get("rate"), 64); err == nil {
		l.rate = v
	}
	if q.Get("cut") != "" {
		l.epoch++
	}
	if q.Get("out") != "" {
		l.session = map[string]bool{}
	}
}

// A file's number is its path, packed.
func (l *lab) path(fid string) string {
	if fid == "0" {
		return l.dir
	}
	b, _ := base64.RawURLEncoding.DecodeString(fid)
	return filepath.Join(l.dir, filepath.Clean("/"+string(b)))
}

func (l *lab) folder(w http.ResponseWriter, r *http.Request, js func(int, any)) {
	dir := l.path(r.URL.Query().Get("pdir_fid"))
	es, err := os.ReadDir(dir)
	if err != nil {
		js(404, map[string]any{"status": 404, "code": 31002, "message": "file not found"})
		return
	}
	all := []map[string]any{}
	for _, e := range es {
		fi, err := os.Stat(filepath.Join(dir, e.Name()))
		if err != nil || strings.HasPrefix(e.Name(), ".") {
			continue
		}
		rel, _ := filepath.Rel(l.dir, filepath.Join(dir, e.Name()))
		all = append(all, map[string]any{"fid": base64.RawURLEncoding.EncodeToString([]byte(rel)), "file_name": e.Name(), "file": !fi.IsDir(), "size": fi.Size(), "updated_at": fi.ModTime().UnixMilli()})
	}
	sort.SliceStable(all, func(i, j int) bool { return !all[i]["file"].(bool) && all[j]["file"].(bool) })
	page, _ := strconv.Atoi(r.URL.Query().Get("_page"))
	size, _ := strconv.Atoi(r.URL.Query().Get("_size"))
	part := all[min(max(page-1, 0)*size, len(all)):min(max(page, 1)*size, len(all))]
	js(200, map[string]any{"status": 200, "code": 0, "data": map[string]any{"list": part}, "metadata": map[string]any{"_total": len(all)}})
}

func (l *lab) file(w http.ResponseWriter, r *http.Request, t, agent string, count func(string, int64)) {
	l.mu.Lock()
	k, ok := l.links[t]
	epoch, life := l.epoch, l.life
	l.mu.Unlock()
	if !ok || life > 0 && time.Since(k.at) > life || !strings.Contains(r.UserAgent(), agent) {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	f, err := os.Open(k.path)
	if err != nil {
		w.WriteHeader(http.StatusNotFound)
		return
	}
	defer f.Close()
	fi, _ := f.Stat()
	count("reads", 1)
	l.mu.Lock()
	l.live++
	l.stats["peak"] = max(l.stats["peak"], l.live)
	l.mu.Unlock()
	defer func() { l.mu.Lock(); l.live--; l.mu.Unlock() }()
	http.ServeContent(w, r, "", fi.ModTime(), &slow{f: f, l: l, epoch: epoch, count: count, begin: time.Now()})
}

// slow brings a file at the lab's speed, and breaks when it is told to. The
// file isn't embedded: the system would send it past Read.
type slow struct {
	f     *os.File
	l     *lab
	epoch int
	count func(string, int64)
	begin time.Time
	n     int64
}

func (s *slow) Seek(at int64, from int) (int64, error) { return s.f.Seek(at, from) }

func (s *slow) Read(p []byte) (int, error) {
	s.l.mu.Lock()
	cut, rate := s.l.epoch != s.epoch, s.l.rate
	s.l.mu.Unlock()
	if cut {
		return 0, io.ErrUnexpectedEOF
	}
	n, err := s.f.Read(p)
	s.n += int64(n)
	s.count("bytes", int64(n))
	if d := time.Duration(float64(s.n)/(rate*1e6)*1e9) - time.Since(s.begin); d > 0 {
		time.Sleep(d)
	}
	return n, err
}

/* ---------- 百度, with the service that keeps the application's secret ---------- */

func (l *lab) baidu(w http.ResponseWriter, r *http.Request, path string, js func(int, any), count func(string, int64)) {
	q := r.URL.Query()
	home := "http://" + r.Host + "/baidu"
	token := func() map[string]any {
		a, b := id(), id()
		l.mu.Lock()
		l.session[a], l.tickets[b] = true, true
		l.mu.Unlock()
		return map[string]any{"access_token": a, "refresh_token": b}
	}
	switch path {
	case "/baiduyun/requests":
		http.SetCookie(w, &http.Cookie{Name: "server_use", Value: "true", Path: "/"})
		js(200, map[string]any{"text": home + "/authorize"})
		return
	case "/authorize":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = io.WriteString(w, `<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>百度</title><style>body{font:17px -apple-system;margin:32px 24px}a{display:block;text-align:center;padding:14px;border-radius:12px;background:#2f54eb;color:#fff;text-decoration:none}</style></head><body><h2>百度网盘</h2><a role="button" href="`+home+`/baiduyun/callback?code=yes">授权</a></body></html>`)
		return
	case "/baiduyun/callback":
		if _, err := r.Cookie("server_use"); err != nil {
			js(500, map[string]any{"text": "Cookie"})
			return
		}
		b, _ := json.Marshal(token())
		w.Header().Set("Location", "/#"+base64.StdEncoding.EncodeToString(b))
		w.WriteHeader(http.StatusFound)
		return
	case "/baiduyun/renewapi":
		l.mu.Lock()
		ok := l.tickets[q.Get("refresh_ui")]
		delete(l.tickets, q.Get("refresh_ui"))
		l.mu.Unlock()
		if !ok {
			js(500, map[string]any{"text": "refresh token has been used"})
			return
		}
		js(200, token())
		return
	}
	l.mu.Lock()
	in := l.session[q.Get("access_token")]
	l.mu.Unlock()
	if !in {
		js(200, map[string]any{"errno": 111})
		return
	}
	switch path {
	case "/nas":
		js(200, map[string]any{"errno": 0})
	case "/file":
		count("folders", 1)
		dir := filepath.Clean("/" + q.Get("dir"))
		es, err := os.ReadDir(filepath.Join(l.dir, dir))
		if err != nil {
			js(200, map[string]any{"errno": -9})
			return
		}
		all := []map[string]any{}
		for _, e := range es {
			fi, err := os.Stat(filepath.Join(l.dir, dir, e.Name()))
			if err != nil || strings.HasPrefix(e.Name(), ".") {
				continue
			}
			p := filepath.Join(dir, e.Name())
			n := number(p)
			l.mu.Lock()
			l.links[strconv.FormatInt(n, 10)] = link{path: filepath.Join(l.dir, p)}
			l.mu.Unlock()
			isdir := 0
			if fi.IsDir() {
				isdir = 1
			}
			all = append(all, map[string]any{"fs_id": n, "path": p, "server_filename": e.Name(), "isdir": isdir, "size": fi.Size(), "local_mtime": fi.ModTime().Unix()})
		}
		start, _ := strconv.Atoi(q.Get("start"))
		limit, _ := strconv.Atoi(q.Get("limit"))
		js(200, map[string]any{"errno": 0, "list": all[min(start, len(all)):min(start+limit, len(all))]})
	case "/multimedia":
		count("links", 1)
		l.mu.Lock()
		k := l.links[strings.Trim(q.Get("fsids"), "[]")]
		t := id()
		l.links[t] = link{k.path, time.Now()}
		l.mu.Unlock()
		js(200, map[string]any{"errno": 0, "list": []any{map[string]any{"dlink": home + "/d?n=" + t}}})
	case "/d":
		l.file(w, r, q.Get("n"), "pan.baidu.com", count)
	}
}

/* ---------- 迅雷 and PikPak ---------- */

func (l *lab) xbase(w http.ResponseWriter, r *http.Request, kind, path string, js func(int, any), count func(string, int64)) {
	home := "http://" + r.Host + "/" + kind
	q := r.URL.Query()
	no := func(code int, what string) {
		js(400, map[string]any{"error": what, "error_code": code, "error_description": what})
	}
	token := func() {
		a, b := id(), id()
		l.mu.Lock()
		l.session[a], l.tickets[b] = true, true
		l.mu.Unlock()
		js(200, map[string]any{"access_token": a, "refresh_token": b, "sub": "1", "token_type": "Bearer", "expires_in": 7200})
	}
	var in map[string]any
	if r.Method == http.MethodPost {
		_ = json.NewDecoder(r.Body).Decode(&in)
	}
	text := func(k string) string { s, _ := in[k].(string); return s }
	switch path {
	case "/v1/auth/device/code":
		t := id()
		l.mu.Lock()
		l.codes[t] = time.Now()
		l.mu.Unlock()
		js(200, map[string]any{"device_code": t, "expires_in": 120, "interval": 1, "verification_uri_complete": home + "/confirm?code=" + t})
		return
	case "/confirm":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		if q.Get("yes") != "" {
			l.mu.Lock()
			l.tickets[q.Get("code")] = true
			l.mu.Unlock()
			_, _ = io.WriteString(w, "OK")
			return
		}
		_, _ = io.WriteString(w, `<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><title>PikPak</title><style>body{font:17px -apple-system;margin:32px 24px}a{display:block;text-align:center;padding:14px;border-radius:12px;background:#306eff;color:#fff;text-decoration:none}</style></head><body><h2>PikPak</h2><a role="button" href="`+home+`/confirm?yes=1&code=`+q.Get("code")+`">确认登录</a></body></html>`)
		return
	case "/v1/auth/token":
		if t := text("refresh_token"); t != "" {
			l.mu.Lock()
			ok := l.tickets[t]
			delete(l.tickets, t)
			l.mu.Unlock()
			if !ok {
				no(4126, "invalid_grant")
				return
			}
			token()
			return
		}
		t := text("device_code")
		l.mu.Lock()
		at, ok := l.codes[t]
		yes := l.tickets[t] || l.confirm && time.Since(at) > 4*time.Second
		l.mu.Unlock()
		switch {
		case !ok:
			no(3, "invalid_argument")
		case yes:
			token()
		default:
			no(4050, "authorization_pending")
		}
		return
	case "/v1/shield/captcha/init":
		t := id()
		l.mu.Lock()
		l.tickets[t] = true
		l.mu.Unlock()
		js(200, map[string]any{"captcha_token": t, "expires_in": 300})
		return
	}
	if n, ok := strings.CutPrefix(path, "/dl/"); ok {
		l.file(w, r, n, map[string]string{"thunder": "Dalvik", "pikpak": "Mozilla"}[kind], count)
		return
	}
	l.mu.Lock()
	in16, in9 := !l.session[strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")], !l.tickets[r.Header.Get("X-Captcha-Token")]
	l.mu.Unlock()
	if in16 {
		no(16, "unauthenticated")
		return
	}
	if in9 {
		no(9, "captcha_invalid")
		return
	}
	if n, ok := strings.CutPrefix(path, "/drive/v1/files/"); ok {
		count("links", 1)
		t := id()
		l.mu.Lock()
		l.links[t] = link{l.path(n), time.Now()}
		l.mu.Unlock()
		js(200, map[string]any{"id": n, "web_content_link": home + "/dl/" + t})
		return
	}
	count("folders", 1)
	top := q.Get("parent_id")
	if top == "" {
		top = "0"
	}
	dir := l.path(top)
	es, err := os.ReadDir(dir)
	if err != nil {
		no(5, "not_found")
		return
	}
	all := []map[string]any{}
	for _, e := range es {
		fi, err := os.Stat(filepath.Join(dir, e.Name()))
		if err != nil || strings.HasPrefix(e.Name(), ".") {
			continue
		}
		rel, _ := filepath.Rel(l.dir, filepath.Join(dir, e.Name()))
		what := "drive#file"
		if fi.IsDir() {
			what = "drive#folder"
		}
		all = append(all, map[string]any{"kind": what, "id": base64.RawURLEncoding.EncodeToString([]byte(rel)), "name": e.Name(), "size": strconv.FormatInt(fi.Size(), 10), "modified_time": fi.ModTime().Format(time.RFC3339)})
	}
	from, _ := strconv.Atoi(q.Get("page_token"))
	limit, _ := strconv.Atoi(q.Get("limit"))
	to, next := min(from+limit, len(all)), ""
	if to < len(all) {
		next = strconv.Itoa(to)
	}
	js(200, map[string]any{"files": all[min(from, to):to], "next_page_token": next})
}

// number stands for a text, for drives whose files have one.
func number(s string) int64 {
	h := fnv.New64a()
	_, _ = h.Write([]byte(s))
	return int64(h.Sum64() >> 12)
}
