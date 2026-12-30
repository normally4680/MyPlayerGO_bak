// Written after the source of OpenList v4.2.10, drivers/123: the signature of a
// question (signPath) and the way to a file (Link) follow it.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"hash/crc32"
	"io"
	"math/rand/v2"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// 123 云盘 as its web page speaks. Its code is read by 123's app or by WeChat.
// The token it gives can't be renewed: once it ends, somebody signs in again.
type pan123Site struct{ api, login, page string }

var pan123At = &pan123Site{api: "https://yun.123pan.com/b/api", login: "https://login.123pan.com/api", page: "https://yun.123pan.com/"}

func init() {
	kinds["pan123"] = kind{
		open: func(s Secret, _ func(Secret)) Drive {
			return &pan123{token: s["token"], links: map[string]pan123Link{}}
		},
		signIn: pan123SignIn,
	}
}

type pan123 struct {
	token string

	mu    sync.Mutex
	next  time.Time // of the next folder
	links map[string]pan123Link
}

type pan123File struct {
	ID    int64     `json:"FileId"`
	Name  string    `json:"FileName"`
	Size  int64     `json:"Size"`
	Type  int       `json:"Type"` // 1: a folder
	Etag  string    `json:"Etag"`
	S3Key string    `json:"S3KeyFlag"`
	Mod   time.Time `json:"UpdateAt"`
}

type pan123Link struct {
	url, referer string
	at           time.Time
}

// pan123LinkLife is how long a link is used without asking for a new one; one
// that ended before is noticed when it is refused.
const pan123LinkLife = time.Hour

// pan123Pause lies between two questions for a folder.
var pan123Pause = 700 * time.Millisecond

// pan123Sign is what the page adds to a question's address.
func pan123Sign(path string, now time.Time, random int) (name, value string) {
	const letters = "adefghlmyi"
	minute := []byte(now.In(china).Format("200601021504"))
	for i, d := range minute {
		minute[i] = letters[d-'0']
	}
	name = strconv.FormatUint(uint64(crc32.ChecksumIEEE(minute)), 10)
	begin := fmt.Sprintf("%d|%d", now.Unix(), random)
	sum := crc32.ChecksumIEEE([]byte(begin + "|" + path + "|web|3|" + name))
	return name, fmt.Sprintf("%d-%d-%d", now.Unix(), random, sum)
}

// pan123Ask puts one question; code is the service's own word on it.
func pan123Ask(ctx context.Context, method, at, token string, in, out any) (code int, err error) {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return 0, err
		}
		body = bytes.NewReader(b)
	}
	r, err := http.NewRequestWithContext(ctx, method, at, body)
	if err != nil {
		return 0, &Fault{Code: 0, Message: "bad address"}
	}
	r.Header.Set("Origin", strings.TrimSuffix(pan123At.page, "/"))
	r.Header.Set("Referer", pan123At.page)
	r.Header.Set("User-Agent", browserAgent)
	r.Header.Set("Platform", "web")
	r.Header.Set("App-Version", "3")
	if in != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := client.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return 0, err
	}
	defer resp.Body.Close()
	var a struct {
		Code *int            `json:"code"`
		Text string          `json:"message"`
		Data json.RawMessage `json:"data"`
	}
	if json.NewDecoder(io.LimitReader(resp.Body, 32<<20)).Decode(&a) != nil || a.Code == nil {
		if resp.StatusCode == http.StatusTooManyRequests {
			return 0, ErrBusy
		}
		return 0, &Fault{Code: resp.StatusCode, Message: "HTTP " + strconv.Itoa(resp.StatusCode)}
	}
	switch *a.Code {
	case 0, 200:
		if out == nil {
			return *a.Code, nil
		}
		return *a.Code, json.Unmarshal(a.Data, out)
	case http.StatusUnauthorized:
		return *a.Code, fmt.Errorf("%w: %s", drives.ErrSignIn, a.Text)
	case http.StatusTooManyRequests:
		return *a.Code, ErrBusy
	}
	return *a.Code, &Fault{Code: *a.Code, Message: a.Text}
}

func (p *pan123) ask(ctx context.Context, method, path string, q url.Values, in, out any) error {
	at, err := url.Parse(pan123At.api + path)
	if err != nil {
		return &Fault{Code: 0, Message: "bad address"}
	}
	if q == nil {
		q = url.Values{}
	}
	name, value := pan123Sign(at.Path, time.Now(), rand.IntN(1e7))
	q.Set(name, value)
	at.RawQuery = q.Encode()
	_, err = pan123Ask(ctx, method, at.String(), p.token, in, out)
	return err
}

func (p *pan123) Root() Item { return Item{ID: "0", Dir: true} }

func (p *pan123) Check(ctx context.Context) error {
	return p.ask(ctx, http.MethodGet, "/user/info", nil, nil, nil)
}

func (p *pan123) turn(ctx context.Context) error {
	p.mu.Lock()
	at := p.next
	if now := time.Now(); at.Before(now) {
		at = now
	}
	p.next = at.Add(pan123Pause)
	p.mu.Unlock()
	return pause(ctx, time.Until(at))
}

func (p *pan123) List(ctx context.Context, dir Item) ([]Item, error) {
	items := []Item{}
	for page := 1; ; page++ {
		if err := p.turn(ctx); err != nil {
			return nil, err
		}
		var a struct {
			Next string       `json:"Next"`
			List []pan123File `json:"InfoList"`
		}
		q := url.Values{"driveId": {"0"}, "limit": {"100"}, "next": {"0"}, "orderBy": {"file_id"}, "orderDirection": {"desc"}, "parentFileId": {dir.ID}, "trashed": {"false"},
			"SearchData": {""}, "Page": {strconv.Itoa(page)}, "OnlyLookAbnormalFile": {"0"}, "event": {"homeListFile"}, "operateType": {"4"}, "inDirectSpace": {"false"}}
		if err := p.ask(ctx, http.MethodGet, "/file/list/new", q, nil, &a); err != nil {
			return nil, err
		}
		for _, f := range a.List {
			id := strconv.FormatInt(f.ID, 10)
			it := Item{ID: id, Name: f.Name, Size: f.Size, Mod: f.Mod, Dir: f.Type == 1}
			if !it.Dir {
				it.Key = f.Etag + "|" + f.S3Key
			}
			items = append(items, it)
		}
		if len(a.List) == 0 || a.Next == "-1" {
			return items, nil
		}
	}
}

func (p *pan123) link(ctx context.Context, f Item, fresh bool) (pan123Link, error) {
	p.mu.Lock()
	l, ok := p.links[f.ID]
	p.mu.Unlock()
	if ok && !fresh && time.Since(l.at) < pan123LinkLife {
		return l, nil
	}
	id, _ := strconv.ParseInt(f.ID, 10, 64)
	etag, key, _ := strings.Cut(f.Key, "|")
	var a struct {
		URL string `json:"DownloadUrl"`
	}
	in := map[string]any{"driveId": 0, "etag": etag, "fileId": id, "fileName": f.Name, "s3keyFlag": key, "size": f.Size, "type": 0}
	if err := p.ask(ctx, http.MethodPost, "/file/download_info", nil, in, &a); err != nil {
		return l, err
	}
	at, err := url.Parse(a.URL)
	if err != nil || a.URL == "" {
		return l, ErrGone
	}
	l = pan123Link{url: a.URL, referer: at.Scheme + "://" + at.Host + "/", at: time.Now()}
	// The real one is packed into it.
	if packed := at.Query().Get("params"); packed != "" {
		b, err := base64.StdEncoding.DecodeString(packed)
		if err != nil {
			return l, &Fault{Code: 0, Message: "bad link"}
		}
		l.url = string(b)
	}
	if l.url, err = pan123Leads(ctx, l.url); err != nil {
		return l, err
	}
	p.mu.Lock()
	if len(p.links) > 200 {
		p.links = map[string]pan123Link{}
	}
	p.links[f.ID] = l
	p.mu.Unlock()
	return l, nil
}

var pan123Straight = &http.Client{Transport: client.Transport, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}

// pan123Leads asks an address where the file lies: it says so by a redirect
// or in its answer.
func pan123Leads(ctx context.Context, at string) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, at, nil)
	if err != nil {
		return "", &Fault{Code: 0, Message: "bad link"}
	}
	r.Header.Set("Referer", pan123At.page)
	r.Header.Set("User-Agent", browserAgent)
	r.Header.Set("Range", "bytes=0-0") // should it be the file already
	resp, err := pan123Straight.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return "", err
	}
	defer resp.Body.Close()
	switch {
	case resp.StatusCode == http.StatusPartialContent:
		return at, nil
	case resp.StatusCode >= 300 && resp.StatusCode < 400:
		if to, err := resp.Location(); err == nil {
			return to.String(), nil
		}
	case resp.StatusCode < 300:
		var a struct {
			Data struct {
				URL string `json:"redirect_url"`
			} `json:"data"`
		}
		if json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&a) == nil && a.Data.URL != "" {
			return a.Data.URL, nil
		}
	}
	return "", &Fault{Code: resp.StatusCode, Message: "the drive refused the file"}
}

func (p *pan123) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for try := 0; ; try++ {
		l, err := p.link(ctx, f, try > 0)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, l.url, http.Header{"User-Agent": {browserAgent}, "Referer": {l.referer}}, from, n)
		if err == nil {
			return body, nil
		}
		var refused *Fault
		if try > 0 || !errors.As(err, &refused) {
			return nil, err
		}
		// The link has run out: a new one.
	}
}

/* ---------- Signing in ---------- */

var pan123Poll = 1500 * time.Millisecond

// What it says of a code, and who has read it.
const (
	pan123Waits   = 0
	pan123Scanned = 1
	pan123Allowed = 3
	pan123WeChat  = 4
)

func pan123SignIn(ctx context.Context, show func(Code)) (Secret, error) {
	for {
		var c struct {
			ID  string `json:"uniID"`
			URL string `json:"url"`
		}
		if _, err := pan123Ask(ctx, http.MethodGet, pan123At.login+"/user/qr-code/generate", "", nil, &c); err != nil {
			return nil, err
		}
		if c.ID == "" || c.URL == "" {
			return nil, &Fault{Code: 0, Message: "no code to scan"}
		}
		text := c.URL + "?env=production&uniID=" + url.QueryEscape(c.ID) + "&source=123pan&type=login"
		show(Code{Text: text})
		token, err := pan123Wait(ctx, c.ID, func() { show(Code{Text: text, Scanned: true}) })
		if err != nil {
			return nil, err
		}
		if token != "" {
			return Secret{"token": token}, nil
		}
	}
}

// pan123Wait asks until the code was confirmed: the token, "" when it ran out
// or was turned down.
func pan123Wait(ctx context.Context, id string, scanned func()) (string, error) {
	was := pan123Waits
	for fails := 0; ; {
		if err := pause(ctx, pan123Poll); err != nil {
			return "", err
		}
		var a struct {
			Status int    `json:"loginStatus"`
			By     int    `json:"scanPlatform"`
			Token  string `json:"token"`
		}
		code, err := pan123Ask(ctx, http.MethodGet, pan123At.login+"/user/qr-code/result?"+url.Values{"uniID": {id}}.Encode(), "", nil, &a)
		switch {
		case ctx.Err() != nil:
			return "", ctx.Err()
		case err != nil:
			if fails++; fails > 8 {
				return "", err
			}
			continue
		}
		fails = 0
		switch {
		case a.Token != "" && (code == 200 || a.Status == pan123Allowed):
			return a.Token, nil
		case a.Status == pan123Allowed && a.By == pan123WeChat:
			return pan123ByWeChat(ctx, id)
		case a.Status == pan123Scanned && was != pan123Scanned:
			scanned()
		case a.Status != pan123Waits && a.Status != pan123Scanned:
			return "", nil
		}
		was = a.Status
	}
}

func pan123ByWeChat(ctx context.Context, id string) (string, error) {
	var w struct {
		Code string `json:"wxCode"`
	}
	if _, err := pan123Ask(ctx, http.MethodPost, pan123At.login+"/user/qr-code/wx_code", "", map[string]any{"uniID": id}, &w); err != nil {
		return "", err
	}
	if w.Code == "" {
		return "", &Fault{Code: 0, Message: "WeChat gave no sign-in"}
	}
	var a struct {
		Token string `json:"token"`
	}
	if _, err := pan123Ask(ctx, http.MethodPost, pan123At.login+"/user/sign_in", "", map[string]any{"from": "web", "wechat_code": w.Code, "type": pan123WeChat, "remember": true}, &a); err != nil {
		return "", err
	}
	if a.Token == "" {
		return "", drives.ErrSignIn
	}
	return a.Token, nil
}
