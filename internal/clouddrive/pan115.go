// Written after the source of OpenList v4.2.10, drivers/115, and of the library
// that uses, https://github.com/SheltonZhu/115driver (MIT: m115.go has its
// LICENSE).
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// 115 is asked as its own browser is. The sign-in is a code its app scans; a
// link works for the program (User-Agent) that asked for it. Its service locks
// out who asks too often.
type pan115Site struct {
	files, link, qr, passport string
}

var pan115At = pan115Site{
	files: "https://webapi.115.com/files", link: "https://proapi.115.com/app/chrome/downurl",
	qr: "https://qrcodeapi.115.com", passport: "https://passportapi.115.com",
}

const pan115Agent = "Mozilla/5.0 115Browser/27.0.5.7"

// SignInAs is the kind of device a sign-in at 115 counts as. One takes the
// place of another of its kind: the desktop is "alipaymini", so a phone and a
// television are something else.
var SignInAs = "wechatmini"

func init() {
	kinds["115"] = kind{
		open: func(s Secret, _ func(Secret)) Drive {
			return &pan115{cookie: s["cookie"], links: map[string]pan115Link{}}
		},
		signIn: pan115SignIn,
	}
}

type pan115 struct {
	cookie string

	mu    sync.Mutex
	next  time.Time // when it may be asked again
	links map[string]pan115Link
}

type pan115Link struct {
	url, cookie string
	at          time.Time
}

const pan115LinkLife = time.Hour

// pan115Pause lies between two questions.
var pan115Pause = 500 * time.Millisecond

func (p *pan115) turn(ctx context.Context) error {
	p.mu.Lock()
	at := p.next
	if now := time.Now(); at.Before(now) {
		at = now
	}
	p.next = at.Add(pan115Pause)
	p.mu.Unlock()
	return pause(ctx, time.Until(at))
}

// pan115Answer is what all its answers have; the numbers come as text at
// times.
type pan115Answer struct {
	State any             `json:"state"`
	Errno json.RawMessage `json:"errno"`
	ErrNo json.RawMessage `json:"errNo"`
	Code  json.RawMessage `json:"code"`
	Error string          `json:"error"`
	Msg   string          `json:"msg"`
	Text  string          `json:"message"`
}

func number(b json.RawMessage) int {
	n, _ := strconv.Atoi(strings.Trim(string(b), `"`))
	return n
}

func (a pan115Answer) fault() error {
	switch s := a.State.(type) {
	case bool:
		if s {
			return nil
		}
	case float64:
		if s != 0 {
			return nil
		}
	}
	code, text := 0, ""
	for _, b := range []json.RawMessage{a.Errno, a.ErrNo, a.Code} {
		if code == 0 {
			code = number(b)
		}
	}
	for _, s := range []string{a.Error, a.Msg, a.Text} {
		if text == "" {
			text = s
		}
	}
	switch code {
	case 99, 990001, 40101032, 40101035, 40101037:
		return fmt.Errorf("%w: %s", drives.ErrSignIn, text)
	case 70005, 231011, 50003, 50015:
		return ErrGone
	}
	if strings.Contains(text, "重新登录") || strings.Contains(text, "请登录") {
		return fmt.Errorf("%w: %s", drives.ErrSignIn, text)
	}
	return &Fault{Code: code, Message: text}
}

// ask115 sends r and reads the answer into out, which holds a pan115Answer.
func ask115(r *http.Request, cookie string, out any) (*http.Response, error) {
	ctx, cancel := context.WithTimeout(r.Context(), askLimit)
	defer cancel()
	r = r.WithContext(ctx)
	r.Header.Set("User-Agent", pan115Agent)
	if cookie != "" {
		r.Header.Set("Cookie", cookie)
	}
	resp, err := client.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return nil, err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	if err != nil {
		return nil, err
	}
	// The page of its watchman, for some hours.
	if resp.StatusCode == http.StatusMethodNotAllowed || resp.StatusCode == http.StatusTooManyRequests || resp.StatusCode == http.StatusForbidden {
		return nil, ErrBusy
	}
	var a pan115Answer
	if json.Unmarshal(b, &a) != nil {
		return nil, &Fault{Code: resp.StatusCode, Message: "unreadable answer"}
	}
	if err := a.fault(); err != nil {
		return nil, err
	}
	return resp, json.Unmarshal(b, out)
}

func (p *pan115) Root() Item { return Item{ID: "0", Dir: true} }

type pan115Page struct {
	CID    json.RawMessage `json:"cid"`
	Count  int             `json:"count"`
	Offset int             `json:"offset"`
	Data   []struct {
		FID  string          `json:"fid"`
		CID  json.RawMessage `json:"cid"`
		Name string          `json:"n"`
		Size json.RawMessage `json:"s"`
		Pick string          `json:"pc"`
		Time json.RawMessage `json:"t"`
		Edit json.RawMessage `json:"te"`
	} `json:"data"`
}

func (p *pan115) page(ctx context.Context, dir string, offset, limit int) (*pan115Page, error) {
	if err := p.turn(ctx); err != nil {
		return nil, err
	}
	q := url.Values{"aid": {"1"}, "cid": {dir}, "o": {"file_name"}, "asc": {"1"}, "offset": {strconv.Itoa(offset)}, "show_dir": {"1"}, "limit": {strconv.Itoa(limit)},
		"snap": {"0"}, "natsort": {"0"}, "record_open_time": {"0"}, "format": {"json"}, "fc_mix": {"0"}}
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, pan115At.files+"?"+q.Encode(), nil)
	if err != nil {
		return nil, err
	}
	var a pan115Page
	if _, err := ask115(r, p.cookie, &a); err != nil {
		return nil, err
	}
	// For a folder that is gone it answers with the first one.
	if got := strings.Trim(string(a.CID), `"`); got != "" && got != dir {
		return nil, ErrGone
	}
	return &a, nil
}

func (p *pan115) Check(ctx context.Context) error {
	_, err := p.page(ctx, "0", 0, 1)
	return err
}

// china is the time zone of the times it writes out.
var china = time.FixedZone("UTC+8", 8*3600)

func pan115Time(all ...json.RawMessage) time.Time {
	for _, b := range all {
		s := strings.Trim(string(b), `"`)
		if n, err := strconv.ParseInt(s, 10, 64); err == nil && n > 0 {
			return time.Unix(n, 0)
		}
		if t, err := time.ParseInLocation("2006-01-02 15:04", s, china); err == nil {
			return t
		}
	}
	return time.Time{}
}

func (p *pan115) List(ctx context.Context, dir Item) ([]Item, error) {
	const size = 1000
	items := []Item{}
	for offset := 0; ; offset += size {
		a, err := p.page(ctx, dir.ID, offset, size)
		if err != nil {
			return nil, err
		}
		for _, f := range a.Data {
			x := Item{ID: f.FID, Key: f.Pick, Name: f.Name, Mod: pan115Time(f.Edit, f.Time)}
			if x.Size, _ = strconv.ParseInt(strings.Trim(string(f.Size), `"`), 10, 64); f.FID == "" {
				x = Item{ID: strings.Trim(string(f.CID), `"`), Name: f.Name, Mod: x.Mod, Dir: true}
			}
			items = append(items, x)
		}
		if len(a.Data) == 0 || offset+size >= a.Count {
			return items, nil
		}
	}
}

func (p *pan115) link(ctx context.Context, f Item, fresh bool) (pan115Link, error) {
	p.mu.Lock()
	l, ok := p.links[f.ID]
	p.mu.Unlock()
	if ok && !fresh && time.Since(l.at) < pan115LinkLife {
		return l, nil
	}
	if err := p.turn(ctx); err != nil {
		return l, err
	}
	key := newM115Key()
	in, _ := json.Marshal(map[string]string{"pickcode": f.Key})
	form := url.Values{"data": {m115Encode(in, key)}}
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, pan115At.link+"?t="+strconv.FormatInt(time.Now().Unix(), 10), strings.NewReader(form.Encode()))
	if err != nil {
		return l, err
	}
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	var a struct {
		Data string `json:"data"`
	}
	resp, err := ask115(r, p.cookie, &a)
	if err != nil {
		return l, err
	}
	b, err := m115Decode(a.Data, key)
	if err != nil {
		return l, err
	}
	var files map[string]struct {
		URL json.RawMessage `json:"url"` // false when there is none
	}
	if err := json.Unmarshal(b, &files); err != nil {
		return l, &Fault{Code: 0, Message: "unreadable answer"}
	}
	for _, x := range files {
		var u struct {
			URL string `json:"url"`
		}
		if json.Unmarshal(x.URL, &u) != nil || u.URL == "" {
			continue
		}
		l = pan115Link{url: u.URL, cookie: p.cookie, at: time.Now()}
		// The link wants the cookies that came with it, too.
		for _, c := range resp.Cookies() {
			l.cookie = withCookie(l.cookie, c.Name, c.Value)
		}
		p.mu.Lock()
		if len(p.links) > 200 {
			p.links = map[string]pan115Link{}
		}
		p.links[f.ID] = l
		p.mu.Unlock()
		return l, nil
	}
	return l, ErrGone
}

func (p *pan115) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for try := 0; ; try++ {
		l, err := p.link(ctx, f, try > 0)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, l.url, http.Header{"Cookie": {l.cookie}, "User-Agent": {pan115Agent}}, from, n)
		if err == nil {
			return body, nil
		}
		var refused *Fault
		if try > 0 || !errors.As(err, &refused) {
			return nil, err
		}
	}
}

/* ---------- Signing in ---------- */

var pan115Poll = time.Second

func pan115SignIn(ctx context.Context, show func(Code)) (Secret, error) {
	for {
		r, err := http.NewRequestWithContext(ctx, http.MethodGet, pan115At.qr+"/api/1.0/web/1.0/token/", nil)
		if err != nil {
			return nil, err
		}
		var t struct {
			Data struct {
				UID  string          `json:"uid"`
				Time json.RawMessage `json:"time"`
				Sign string          `json:"sign"`
				Code string          `json:"qrcode"`
			} `json:"data"`
		}
		if _, err := ask115(r, "", &t); err != nil {
			return nil, err
		}
		if t.Data.UID == "" {
			return nil, &Fault{Code: 0, Message: "no code to scan"}
		}
		text := t.Data.Code
		if text == "" {
			text = "https://115.com/scan/dg-" + t.Data.UID
		}
		show(Code{Text: text})
		q := url.Values{"uid": {t.Data.UID}, "time": {strings.Trim(string(t.Data.Time), `"`)}, "sign": {t.Data.Sign}}
		yes, err := pan115Wait(ctx, q, func() { show(Code{Text: text, Scanned: true}) })
		if err != nil {
			return nil, err
		}
		if yes {
			return pan115Take(ctx, t.Data.UID)
		}
	}
}

// pan115Wait asks until the code was confirmed; false when it ran out.
func pan115Wait(ctx context.Context, q url.Values, scanned func()) (bool, error) {
	for fails := 0; ; {
		if err := pause(ctx, pan115Poll); err != nil {
			return false, err
		}
		q.Set("_", strconv.FormatInt(time.Now().UnixMilli(), 10))
		r, err := http.NewRequestWithContext(ctx, http.MethodGet, pan115At.qr+"/get/status/?"+q.Encode(), nil)
		if err != nil {
			return false, err
		}
		var a struct {
			Data struct {
				Status *int `json:"status"`
			} `json:"data"`
		}
		_, err = ask115(r, "", &a)
		var said *Fault
		switch {
		case ctx.Err() != nil:
			return false, ctx.Err()
		case errors.As(err, &said) && said.Code != 0 || errors.Is(err, drives.ErrSignIn):
			return false, nil // the code isn't known any more
		case errors.Is(err, context.DeadlineExceeded):
			continue // it keeps a question open until something happens
		case err != nil:
			if fails++; fails > 8 {
				return false, err
			}
			continue
		}
		fails = 0
		if a.Data.Status == nil {
			continue
		}
		switch s := *a.Data.Status; {
		case s < 0:
			return false, nil
		case s == 1:
			scanned()
		case s == 2:
			return true, nil
		}
	}
}

// pan115Take makes the confirmed code a sign-in.
func pan115Take(ctx context.Context, uid string) (Secret, error) {
	form := url.Values{"account": {uid}, "app": {SignInAs}}
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, pan115At.passport+"/app/1.0/"+SignInAs+"/1.0/login/qrcode/", strings.NewReader(form.Encode()))
	if err != nil {
		return nil, err
	}
	r.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	var a struct {
		Data struct {
			Cookie map[string]string `json:"cookie"`
		} `json:"data"`
	}
	if _, err := ask115(r, "", &a); err != nil {
		return nil, err
	}
	all := ""
	for _, name := range []string{"UID", "CID", "SEID", "KID"} {
		if v := a.Data.Cookie[name]; v != "" {
			all = withCookie(all, name, v)
		}
	}
	if cookieOf(all, "UID") == "" || cookieOf(all, "SEID") == "" {
		return nil, drives.ErrSignIn
	}
	return Secret{"cookie": all}, nil
}
