// Written after the source of OpenList v4.2.10, drivers/aliyundrive_open, and
// of its token service, https://github.com/OpenListTeam/OpenList-APIPages.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// 阿里云盘 has an open interface, used here as the OpenList team's application
// (oplist): the same as on the desktop. Its code is read by the drive's app.
//
// The service counts: so many questions a second, and so many connections to
// files at once, for some accounts a single one.
type aliyunSite struct{ api, tokens, page string }

var aliyunAt = &aliyunSite{api: "https://openapi.alipan.com", tokens: drives.TokenSite, page: "https://www.aliyundrive.com/o/oauth/authorize"}

func init() {
	kinds["aliyun"] = kind{
		open: func(s Secret, save func(Secret)) Drive {
			a := &aliyun{links: map[string]aliyunLink{}, live: map[*aliyunBody]bool{}}
			a.set("alicloud", "alicloud_qr", s, save)
			return a
		},
		signIn: aliyunSignIn,
	}
}

type aliyun struct {
	oplist
	lists, asksLink pace

	mu    sync.Mutex
	space string // the part of the drive that is shown
	links map[string]aliyunLink
	live  map[*aliyunBody]bool // the connections that are open
}

type aliyunLink struct {
	url string
	at  time.Time
}

// aliyunLinkLife: asked for four hours, some accounts get less. One that
// ended before is noticed when it is refused.
const aliyunLinkLife = 10 * time.Minute

// pace keeps questions apart.
type pace struct {
	mu   sync.Mutex
	next time.Time
}

func (p *pace) turn(ctx context.Context, gap time.Duration) error {
	p.mu.Lock()
	at := p.next
	if now := time.Now(); at.Before(now) {
		at = now
	}
	p.next = at.Add(gap)
	p.mu.Unlock()
	return pause(ctx, time.Until(at))
}

// Four folders and one link a second are allowed.
var aliyunListGap, aliyunLinkGap = 260 * time.Millisecond, 1100 * time.Millisecond

func (a *aliyun) ask(ctx context.Context, path string, in, out any) error {
	b, err := json.Marshal(in)
	if err != nil {
		return err
	}
	for try := 0; ; try++ {
		token := a.token()
		if token == "" {
			if err := a.renew(ctx, aliyunAt.tokens, token); err != nil {
				return err
			}
			token = a.token()
		}
		code, err := aliyunAsk(ctx, path, token, b, out)
		switch {
		case err == nil:
			return nil
		case code == "AccessTokenInvalid", code == "AccessTokenExpired", code == "I400JD":
			if try > 0 {
				return drives.ErrSignIn
			}
			if err := a.renew(ctx, aliyunAt.tokens, token); err != nil {
				return err
			}
		case strings.HasPrefix(code, "NotFound."):
			return ErrGone
		case code == "TooManyRequests":
			return ErrBusy
		default:
			return err
		}
	}
}

func aliyunAsk(ctx context.Context, path, token string, in []byte, out any) (code string, err error) {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, aliyunAt.api+path, bytes.NewReader(in))
	if err != nil {
		return "", &Fault{Message: "bad address"}
	}
	r.Header.Set("Authorization", "Bearer "+token)
	r.Header.Set("Content-Type", "application/json")
	r.Header.Set("User-Agent", browserAgent)
	resp, err := client.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	if err != nil {
		return "", err
	}
	if resp.StatusCode < 400 {
		return "", json.Unmarshal(b, out)
	}
	var e struct {
		Code string `json:"code"`
		Text string `json:"message"`
	}
	_ = json.Unmarshal(b, &e)
	if e.Text == "" {
		e.Text = "HTTP " + strconv.Itoa(resp.StatusCode)
	}
	if resp.StatusCode == http.StatusTooManyRequests {
		return e.Code, ErrBusy
	}
	return e.Code, &Fault{Code: resp.StatusCode, Message: e.Text}
}

// part is the space that is shown: 资源库, as on the desktop; an old account
// has one space only.
func (a *aliyun) part(ctx context.Context) (string, error) {
	a.mu.Lock()
	id := a.space
	a.mu.Unlock()
	if id != "" {
		return id, nil
	}
	var d struct {
		Resource string `json:"resource_drive_id"`
		Default  string `json:"default_drive_id"`
	}
	if err := a.ask(ctx, "/adrive/v1.0/user/getDriveInfo", struct{}{}, &d); err != nil {
		return "", err
	}
	if id = d.Resource; id == "" {
		id = d.Default
	}
	if id == "" {
		return "", &Fault{Message: "the account has no drive"}
	}
	a.mu.Lock()
	a.space = id
	a.mu.Unlock()
	return id, nil
}

func (a *aliyun) Root() Item { return Item{ID: "root", Dir: true} }

func (a *aliyun) Check(ctx context.Context) error {
	a.mu.Lock()
	a.space = ""
	a.mu.Unlock()
	_, err := a.part(ctx)
	return err
}

func (a *aliyun) List(ctx context.Context, dir Item) ([]Item, error) {
	space, err := a.part(ctx)
	if err != nil {
		return nil, err
	}
	items := []Item{}
	for marker := ""; ; {
		if err := a.lists.turn(ctx, aliyunListGap); err != nil {
			return nil, err
		}
		var l struct {
			Next  string `json:"next_marker"`
			Items []struct {
				ID   string    `json:"file_id"`
				Name string    `json:"name"`
				Size int64     `json:"size"`
				Type string    `json:"type"`
				Mod  time.Time `json:"updated_at"`
			} `json:"items"`
		}
		in := map[string]any{"drive_id": space, "parent_file_id": dir.ID, "limit": 200, "marker": marker, "order_by": "name", "order_direction": "ASC"}
		if err := a.ask(ctx, "/adrive/v1.0/openFile/list", in, &l); err != nil {
			return nil, err
		}
		for _, f := range l.Items {
			items = append(items, Item{ID: f.ID, Name: f.Name, Size: f.Size, Mod: f.Mod, Dir: f.Type == "folder"})
		}
		if l.Next == "" || l.Next == marker {
			return items, nil
		}
		marker = l.Next
	}
}

func (a *aliyun) link(ctx context.Context, id string, fresh bool) (string, error) {
	a.mu.Lock()
	l, ok := a.links[id]
	a.mu.Unlock()
	if ok && !fresh && time.Since(l.at) < aliyunLinkLife {
		return l.url, nil
	}
	space, err := a.part(ctx)
	if err != nil {
		return "", err
	}
	if err := a.asksLink.turn(ctx, aliyunLinkGap); err != nil {
		return "", err
	}
	var d struct {
		URL string `json:"url"`
	}
	if err := a.ask(ctx, "/adrive/v1.0/openFile/getDownloadUrl", map[string]any{"drive_id": space, "file_id": id, "expire_sec": 14400}, &d); err != nil {
		return "", err
	}
	if d.URL == "" {
		return "", ErrGone
	}
	a.mu.Lock()
	if len(a.links) > 200 {
		a.links = map[string]aliyunLink{}
	}
	a.links[id] = aliyunLink{d.URL, time.Now()}
	a.mu.Unlock()
	return d.URL, nil
}

// aliyunFull says a file was refused for the connections that are open.
func aliyunFull(err error) bool {
	var f *Fault
	return errors.As(err, &f) && f.Code == http.StatusForbidden && strings.Contains(f.Why, "ExceedMaxConcurrency")
}

// aliyunAgain is how long it is waited after a connection was closed, until
// the service has noticed.
var aliyunAgain = 250 * time.Millisecond

func (a *aliyun) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for renewed, full := false, 0; ; {
		u, err := a.link(ctx, f.ID, renewed)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, u, http.Header{"User-Agent": {browserAgent}}, from, n)
		var refused *Fault
		switch {
		case err == nil:
			b := &aliyunBody{ReadCloser: body, of: a, used: time.Now()}
			a.mu.Lock()
			a.live[b] = true
			a.mu.Unlock()
			return b, nil
		case aliyunFull(err):
			// The one that was read from the longest ago makes room; who
			// reads it goes on with a new one.
			if full++; full > 4 {
				return nil, ErrBusy
			}
			a.closeOldest()
			if err := pause(ctx, aliyunAgain<<(full-1)); err != nil {
				return nil, err
			}
		case !errors.As(err, &refused) || renewed:
			return nil, err
		default: // the link has run out: a new one
			renewed = true
		}
	}
}

func (a *aliyun) closeOldest() {
	a.mu.Lock()
	var old *aliyunBody
	for b := range a.live {
		if old == nil || b.used.Before(old.used) {
			old = b
		}
	}
	a.mu.Unlock()
	if old != nil {
		_ = old.Close()
	}
}

// aliyunBody is a connection that is counted.
type aliyunBody struct {
	io.ReadCloser
	of   *aliyun
	used time.Time // under of.mu
}

func (b *aliyunBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.of.mu.Lock()
	b.used = time.Now()
	b.of.mu.Unlock()
	return n, err
}

func (b *aliyunBody) Close() error {
	b.of.mu.Lock()
	delete(b.of.live, b)
	b.of.mu.Unlock()
	return b.ReadCloser.Close()
}

/* ---------- Signing in ---------- */

var aliyunPoll = 2 * time.Second

// aliyunCodeLife: the service says when a code has run out, but not always.
const aliyunCodeLife = 3 * time.Minute

func aliyunSignIn(ctx context.Context, show func(Code)) (Secret, error) {
	for {
		jar, _ := cookiejar.New(nil) // the token service knows the sign-in by it
		hc := &http.Client{Transport: client.Transport, Jar: jar}
		var q struct {
			Text any    `json:"text"`
			SID  string `json:"sid"`
		}
		ask, cancel := context.WithTimeout(ctx, askLimit)
		code, err := getJSON(ask, hc, aliyunAt.tokens+"/alicloud/requests?"+url.Values{"client_uid": {""}, "client_key": {""}, "driver_txt": {"alicloud_qr"}, "server_use": {"true"}}.Encode(), browserAgent, &q)
		cancel()
		if err != nil {
			return nil, err
		}
		if q.SID == "" {
			return nil, &Fault{Code: code, Message: "no code to scan"}
		}
		text := aliyunAt.page + "?" + url.Values{"sid": {q.SID}}.Encode()
		show(Code{Text: text})
		s, err := aliyunWait(ctx, hc, q.SID, func() { show(Code{Text: text, Scanned: true}) })
		if err != nil || s != nil {
			return s, err
		}
	}
}

// aliyunWait asks until the code was confirmed; nil when it ran out.
func aliyunWait(ctx context.Context, hc *http.Client, sid string, scanned func()) (Secret, error) {
	begin, was := time.Now(), false
	for fails := 0; ; {
		if err := pause(ctx, aliyunPoll); err != nil {
			return nil, err
		}
		over := time.Since(begin) > aliyunCodeLife
		var a struct {
			Text    any    `json:"text"`
			Access  string `json:"access_token"`
			Refresh string `json:"refresh_token"`
		}
		ask, cancel := context.WithTimeout(ctx, askLimit)
		code, err := getJSON(ask, hc, aliyunAt.tokens+"/alicloud/callback?"+url.Values{"grant_type": {"authorization_code"}, "code": {sid}}.Encode(), browserAgent, &a)
		cancel()
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if err != nil {
			if fails++; fails > 8 {
				return nil, err
			}
			continue
		}
		fails = 0
		text, _ := a.Text.(string)
		switch {
		case a.Refresh != "":
			return Secret{"access": a.Access, "refresh": a.Refresh}, nil
		case strings.Contains(text, "ScanSuccess"):
			if !was {
				was = true
				scanned()
			}
		case strings.Contains(text, "Expired"), over && strings.Contains(text, "WaitLogin"):
			return nil, nil
		case strings.Contains(text, "WaitLogin"):
		default:
			return nil, &Fault{Code: code, Message: "the code was refused"}
		}
	}
}
