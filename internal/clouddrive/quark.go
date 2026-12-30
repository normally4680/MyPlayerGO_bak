// Written after the source of OpenList v4.2.10, drivers/quark_uc.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.
//
// The addresses and values of Quark's sign-in by a code were first learnt from
// QuarkApi.java of AndroidCatVodSpider
// (https://git.nixnet.services/dongge/AndroidCatVodSpider) and then checked
// against the script of Quark's own page. None of its code is here.

package clouddrive

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"html"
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

// 夸克 and UC are one service under two names. The sign-in is the cookies of
// their web page; its links work only with them and as the drive's own
// program (a browser is refused large files).
type quarkSite struct {
	api, pr, referer, agent string
	// sign-in
	uop, clientID string // where a code is asked for, and as whom
	scan          string // the address in the code
	bizStr        string
	account       string // where the ticket becomes cookies
	page          string // the sign-in page for a phone: it posts its ticket
}

func quarkAgent(name string) string {
	return "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) " + name + "/2.5.20 Chrome/100.0.4896.160 Electron/18.3.5.4-b478491100 Safari/537.36 Channel/pckk_other_ch"
}

const browserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36"

var quarkSites = map[string]*quarkSite{
	"quark": {
		api: "https://drive.quark.cn/1/clouddrive", pr: "ucpro", referer: "https://pan.quark.cn", agent: quarkAgent("quark-cloud-drive"),
		uop: "https://uop.quark.cn", clientID: "532", scan: "https://su.quark.cn/4_eMHBJ", bizStr: "S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0",
		account: "https://pan.quark.cn/account/info",
		page:    "https://uop.quark.cn/cas/custom/login?custom_login_type=mobile&client_id=503&display=mobile",
	},
	"uc": {
		api: "https://pc-api.uc.cn/1/clouddrive", pr: "UCBrowser", referer: "https://drive.uc.cn", agent: quarkAgent("uc-cloud-drive"),
		uop: "https://api.open.uc.cn", clientID: "381", scan: "https://su.uc.cn/1_n0ZCv", bizStr: "S:custom|C:titlebar_fix",
		account: "https://drive.uc.cn/account/info",
		page:    "https://api.open.uc.cn/cas/custom/login?custom_login_type=mobile&client_id=455&display=mobile",
	},
}

func init() {
	for id, site := range quarkSites {
		kinds[id] = kind{
			open:   func(s Secret, save func(Secret)) Drive { return newQuark(site, s, save) },
			signIn: site.signIn,
			page:   func(context.Context) (Page, error) { return Page{URL: site.page}, nil },
			ticket: site.byTicket,
		}
	}
}

// quarkSession is the cookie that says somebody is signed in; quarkShort the
// one that is renewed with the answers.
const quarkSession, quarkShort = "__pus", "__puus"

func cookieOf(all, name string) string {
	for _, p := range strings.Split(all, ";") {
		if k, v, ok := strings.Cut(strings.TrimSpace(p), "="); ok && k == name {
			return v
		}
	}
	return ""
}

func withCookie(all, name, value string) string {
	parts := []string{}
	for _, p := range strings.Split(all, ";") {
		p = strings.TrimSpace(p)
		if k, _, _ := strings.Cut(p, "="); p != "" && k != name {
			parts = append(parts, p)
		}
	}
	return strings.Join(append(parts, name+"="+value), "; ")
}

/* ---------- Folders and files ---------- */

type quark struct {
	site *quarkSite
	save func(Secret)

	mu     sync.Mutex
	cookie string
	links  map[string]quarkLink
}

type quarkLink struct {
	url string
	at  time.Time
}

// quarkLinkLife is how long a link is used without asking for a new one; one
// that ended before is noticed when it is refused.
const quarkLinkLife = 2 * time.Hour

func newQuark(site *quarkSite, s Secret, save func(Secret)) *quark {
	return &quark{site: site, save: save, cookie: s["cookie"], links: map[string]quarkLink{}}
}

func (q *quark) Root() Item { return Item{ID: "0", Dir: true} }

func (q *quark) header() http.Header {
	q.mu.Lock()
	defer q.mu.Unlock()
	return http.Header{"Cookie": {q.cookie}, "Referer": {q.site.referer}, "User-Agent": {q.site.agent}}
}

// renew takes over the cookies an answer changes.
func (q *quark) renew(resp *http.Response) {
	q.mu.Lock()
	now := q.cookie
	for _, c := range resp.Cookies() {
		if (c.Name == quarkShort || c.Name == quarkSession) && c.Value != "" && c.MaxAge >= 0 {
			now = withCookie(now, c.Name, c.Value)
		}
	}
	changed := now != q.cookie
	q.cookie = now
	q.mu.Unlock()
	if changed && q.save != nil {
		q.save(Secret{"cookie": now})
	}
}

func (q *quark) ask(ctx context.Context, method, path string, query url.Values, in, out any) error {
	if query == nil {
		query = url.Values{}
	}
	query.Set("pr", q.site.pr)
	query.Set("fr", "pc")
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(b)
	}
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, method, q.site.api+path+"?"+query.Encode(), body)
	if err != nil {
		return err
	}
	r.Header = q.header()
	r.Header.Set("Accept", "application/json, text/plain, */*")
	if in != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	resp, err := client.Do(r)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	if err != nil {
		return err
	}
	var e struct {
		Status  int    `json:"status"`
		Code    int    `json:"code"`
		Message string `json:"message"`
	}
	if json.Unmarshal(b, &e) != nil {
		e.Status, e.Message = resp.StatusCode, "HTTP "+strconv.Itoa(resp.StatusCode)
		if resp.StatusCode < 400 {
			return &Fault{Code: resp.StatusCode, Message: "unreadable answer"}
		}
	}
	switch {
	case e.Status == http.StatusUnauthorized, e.Code == 31001, strings.Contains(strings.ToLower(e.Message), "require login"):
		return fmt.Errorf("%w: %s", drives.ErrSignIn, e.Message)
	case resp.StatusCode == http.StatusTooManyRequests, e.Status == http.StatusTooManyRequests:
		return ErrBusy
	case e.Code == 23008, e.Code == 31002, resp.StatusCode == http.StatusNotFound:
		return ErrGone
	case e.Status >= 400 || e.Code != 0:
		return &Fault{Code: e.Code, Message: e.Message}
	}
	q.renew(resp)
	if out == nil {
		return nil
	}
	return json.Unmarshal(b, out)
}

func (q *quark) Check(ctx context.Context) error {
	return q.ask(ctx, http.MethodGet, "/config", nil, nil, nil)
}

func (q *quark) List(ctx context.Context, dir Item) ([]Item, error) {
	const size = 100
	items := []Item{}
	for page := 1; ; page++ {
		var a struct {
			Data struct {
				List []struct {
					ID   string `json:"fid"`
					Name string `json:"file_name"`
					Size int64  `json:"size"`
					File bool   `json:"file"`
					Mod  int64  `json:"updated_at"`
				} `json:"list"`
			} `json:"data"`
			Meta struct {
				Total int `json:"_total"`
			} `json:"metadata"`
		}
		query := url.Values{"pdir_fid": {dir.ID}, "_page": {strconv.Itoa(page)}, "_size": {strconv.Itoa(size)}, "_fetch_total": {"1"},
			"fetch_all_file": {"1"}, "fetch_risk_file_name": {"1"}, "_sort": {"file_type:asc,file_name:asc"}}
		if err := q.ask(ctx, http.MethodGet, "/file/sort", query, nil, &a); err != nil {
			return nil, err
		}
		for _, f := range a.Data.List {
			items = append(items, Item{ID: f.ID, Name: html.UnescapeString(f.Name), Size: f.Size, Mod: time.UnixMilli(f.Mod), Dir: !f.File})
		}
		if len(a.Data.List) == 0 || page*size >= a.Meta.Total {
			return items, nil
		}
	}
}

func (q *quark) link(ctx context.Context, id string, fresh bool) (string, error) {
	q.mu.Lock()
	l, ok := q.links[id]
	q.mu.Unlock()
	if ok && !fresh && time.Since(l.at) < quarkLinkLife {
		return l.url, nil
	}
	var a struct {
		Data []struct {
			URL string `json:"download_url"`
		} `json:"data"`
	}
	if err := q.ask(ctx, http.MethodPost, "/file/download", nil, map[string]any{"fids": []string{id}}, &a); err != nil {
		return "", err
	}
	if len(a.Data) == 0 || a.Data[0].URL == "" {
		return "", ErrGone
	}
	q.mu.Lock()
	if len(q.links) > 200 {
		q.links = map[string]quarkLink{}
	}
	q.links[id] = quarkLink{a.Data[0].URL, time.Now()}
	q.mu.Unlock()
	return a.Data[0].URL, nil
}

func (q *quark) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for try := 0; ; try++ {
		u, err := q.link(ctx, f.ID, try > 0)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, u, q.header(), from, n)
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

// openRange reads a part of the file a link leads to. A refusal is a Fault.
func openRange(ctx context.Context, link string, h http.Header, from, n int64) (io.ReadCloser, error) {
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, link, nil)
	if err != nil {
		return nil, &Fault{Code: 0, Message: "bad link"} // the error would name it
	}
	r.Header = h
	r.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", from, from+n-1))
	resp, err := client.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err // without the link: it opens the file to anybody
		}
		return nil, err
	}
	if resp.StatusCode == http.StatusPartialContent || resp.StatusCode == http.StatusOK && from == 0 {
		return resp.Body, nil
	}
	why, _ := io.ReadAll(io.LimitReader(resp.Body, 4<<10))
	resp.Body.Close()
	if resp.StatusCode == http.StatusTooManyRequests {
		return nil, ErrBusy
	}
	return nil, &Fault{Code: resp.StatusCode, Message: "the drive refused the file", Why: string(why)}
}

/* ---------- Signing in ---------- */

func newID() string {
	var b [16]byte
	_, _ = rand.Read(b[:])
	b[6], b[8] = b[6]&0x0f|0x40, b[8]&0x3f|0x80
	return fmt.Sprintf("%x-%x-%x-%x-%x", b[:4], b[4:6], b[6:8], b[8:10], b[10:])
}

// What the sign-in service says of a code.
const (
	quarkOK      = 2000000
	quarkWaiting = 50004001
	quarkExpired = 50004002
)

var quarkPoll = 1500 * time.Millisecond

func (s *quarkSite) cas(ctx context.Context, hc *http.Client, name string, query url.Values) (status int, members map[string]any, err error) {
	query.Set("client_id", s.clientID)
	query.Set("v", "1.2")
	query.Set("request_id", newID())
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, s.uop+"/cas/ajax/"+name+"?"+query.Encode(), nil)
	if err != nil {
		return 0, nil, err
	}
	r.Header.Set("User-Agent", browserAgent)
	r.Header.Set("Referer", s.referer+"/")
	resp, err := hc.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return 0, nil, err
	}
	defer resp.Body.Close()
	var a struct {
		Status  int    `json:"status"`
		Message string `json:"message"`
		Data    struct {
			Members map[string]any `json:"members"`
		} `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&a); err != nil {
		return 0, nil, &Fault{Code: resp.StatusCode, Message: "unreadable answer"}
	}
	return a.Status, a.Data.Members, nil
}

func (s *quarkSite) signIn(ctx context.Context, show func(Code)) (Secret, error) {
	jar, _ := cookiejar.New(nil)
	hc := &http.Client{Transport: client.Transport, Jar: jar}
	for {
		status, m, err := s.cas(ctx, hc, "getTokenForQrcodeLogin", url.Values{})
		if err != nil {
			return nil, err
		}
		token, _ := m["token"].(string)
		if status != quarkOK || token == "" {
			return nil, &Fault{Code: status, Message: "no code to scan"}
		}
		q := url.Values{"token": {token}, "client_id": {s.clientID}, "ssb": {"weblogin"}, "uc_param_str": {""}, "uc_biz_str": {s.bizStr}}
		show(Code{Text: s.scan + "?" + q.Encode()})
		ticket, err := s.wait(ctx, hc, token)
		if err != nil {
			return nil, err
		}
		if ticket != "" {
			return s.exchange(ctx, hc, jar, ticket, "scan")
		}
	}
}

// wait asks until the code was confirmed: its ticket, "" when it ran out.
func (s *quarkSite) wait(ctx context.Context, hc *http.Client, token string) (string, error) {
	for fails := 0; ; {
		if err := pause(ctx, quarkPoll); err != nil {
			return "", err
		}
		status, m, err := s.cas(ctx, hc, "getServiceTicketByQrcodeToken", url.Values{"token": {token}})
		switch {
		case ctx.Err() != nil:
			return "", ctx.Err()
		case err != nil: // the phone may have been away for a moment
			if fails++; fails > 8 {
				return "", err
			}
			continue
		case status == quarkOK:
			if t, _ := m["service_ticket"].(string); t != "" {
				return t, nil
			}
		case status == quarkExpired:
			return "", nil
		case status != quarkWaiting:
			if fails++; fails > 8 {
				return "", &Fault{Code: status, Message: "the code was refused"}
			}
			continue
		}
		fails = 0
	}
}

// byTicket is the sign-in on the drive's own page.
func (s *quarkSite) byTicket(ctx context.Context, ticket string) (Secret, error) {
	jar, _ := cookiejar.New(nil)
	return s.exchange(ctx, &http.Client{Transport: client.Transport, Jar: jar}, jar, ticket, "")
}

// exchange turns the ticket into the cookies of the web page. way is "scan"
// for a code.
func (s *quarkSite) exchange(ctx context.Context, hc *http.Client, jar *cookiejar.Jar, ticket, way string) (Secret, error) {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	q := url.Values{"st": {ticket}}
	if way != "" {
		q.Set("lw", way)
	}
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, s.account+"?"+q.Encode(), nil)
	if err != nil {
		return nil, err
	}
	r.Header.Set("User-Agent", browserAgent)
	r.Header.Set("Referer", s.referer+"/")
	resp, err := hc.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return nil, err
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 1<<20))
	resp.Body.Close()
	at, err := url.Parse(s.api)
	if err != nil {
		return nil, err
	}
	parts := []string{}
	for _, c := range jar.Cookies(at) {
		parts = append(parts, c.Name+"="+c.Value)
	}
	// Those of the page's own host, too.
	for _, c := range jar.Cookies(r.URL) {
		if p := c.Name + "=" + c.Value; cookieOf(strings.Join(parts, "; "), c.Name) == "" {
			parts = append(parts, p)
		}
	}
	all := strings.Join(parts, "; ")
	if cookieOf(all, quarkSession) == "" {
		return nil, drives.ErrSignIn
	}
	return Secret{"cookie": all}, nil
}
