// Written after the source of OpenList v4.2.10, drivers/baidu_netdisk, and of
// its token service, https://github.com/OpenListTeam/OpenList-APIPages.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// 百度 has an open interface. Who may use it is an application with a secret;
// the one here is the OpenList team's, whose service (drives.TokenSite) makes
// and renews the tokens, as it does for OpenList on the desktop. A token to
// renew with works once: a phone and a television have one each.
type baiduSite struct {
	api, tokens string
}

var baiduAt = &baiduSite{api: "https://pan.baidu.com/rest/2.0/xpan", tokens: drives.TokenSite}

// baiduAgent is what its links want to hear.
const baiduAgent = "pan.baidu.com"

func init() {
	kinds["baidu"] = kind{
		open: func(s Secret, save func(Secret)) Drive {
			b := &baidu{links: map[string]baiduLink{}}
			b.set("baiduyun", "baiduyun_go", s, save)
			return b
		},
		page:   baiduPage,
		ticket: baiduTicket,
	}
}

type baidu struct {
	oplist

	mu    sync.Mutex
	links map[string]baiduLink
}

type baiduLink struct {
	url string
	at  time.Time
}

// baiduLinkLife: they live for eight hours.
const baiduLinkLife = 6 * time.Hour

func (b *baidu) Root() Item { return Item{ID: "/", Dir: true} }

// getJSON reads an answer; errors don't name the address, which may hold a
// token.
func getJSON(ctx context.Context, hc *http.Client, at, agent string, out any) (int, error) {
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, at, nil)
	if err != nil {
		return 0, &Fault{Code: 0, Message: "bad address"}
	}
	r.Header.Set("User-Agent", agent)
	resp, err := hc.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return 0, err
	}
	defer resp.Body.Close()
	if err := json.NewDecoder(io.LimitReader(resp.Body, 32<<20)).Decode(out); err != nil {
		return resp.StatusCode, &Fault{Code: resp.StatusCode, Message: "unreadable answer"}
	}
	return resp.StatusCode, nil
}

func (b *baidu) ask(ctx context.Context, what string, q url.Values, out any) error {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	for try := 0; ; try++ {
		token := b.token()
		q.Set("access_token", token)
		var raw json.RawMessage
		code, err := getJSON(ctx, client, baiduAt.api+"/"+what+"?"+q.Encode(), baiduAgent, &raw)
		if err != nil {
			return err
		}
		var e struct {
			Errno int    `json:"errno"`
			Msg   string `json:"errmsg"`
			Error string `json:"error"`
		}
		_ = json.Unmarshal(raw, &e)
		switch e.Errno {
		case 0:
			if code >= 400 {
				return &Fault{Code: code, Message: e.Error}
			}
			return json.Unmarshal(raw, out)
		case 111, -6, 20015, 20016, 20017:
			if try > 0 {
				return drives.ErrSignIn
			}
			if err := b.renew(ctx, baiduAt.tokens, token); err != nil {
				return err
			}
		case -9, 31066, 12:
			return ErrGone
		case 31034, 20012:
			return ErrBusy
		default:
			return &Fault{Code: e.Errno, Message: e.Msg}
		}
	}
}

func (b *baidu) Check(ctx context.Context) error {
	var a struct{}
	return b.ask(ctx, "nas", url.Values{"method": {"uinfo"}}, &a)
}

func (b *baidu) List(ctx context.Context, dir Item) ([]Item, error) {
	const size = 1000
	items := []Item{}
	for start := 0; ; start += size {
		var a struct {
			List []struct {
				ID    int64  `json:"fs_id"`
				Path  string `json:"path"`
				Name  string `json:"server_filename"`
				Size  int64  `json:"size"`
				Dir   int    `json:"isdir"`
				Mod   int64  `json:"server_mtime"`
				Local int64  `json:"local_mtime"`
			} `json:"list"`
		}
		q := url.Values{"method": {"list"}, "dir": {dir.ID}, "web": {"web"}, "order": {"name"}, "start": {strconv.Itoa(start)}, "limit": {strconv.Itoa(size)}}
		if err := b.ask(ctx, "file", q, &a); err != nil {
			return nil, err
		}
		for _, f := range a.List {
			x := Item{ID: f.Path, Key: strconv.FormatInt(f.ID, 10), Name: f.Name, Size: f.Size, Dir: f.Dir == 1}
			if x.Name == "" {
				x.Name = path.Base(f.Path)
			}
			if at := max(f.Local, 0); at > 0 {
				x.Mod = time.Unix(at, 0)
			} else if f.Mod > 0 {
				x.Mod = time.Unix(f.Mod, 0)
			}
			items = append(items, x)
		}
		if len(a.List) < size {
			return items, nil
		}
	}
}

func (b *baidu) link(ctx context.Context, f Item, fresh bool) (string, error) {
	b.mu.Lock()
	l, ok := b.links[f.Key]
	b.mu.Unlock()
	if !ok || fresh || time.Since(l.at) > baiduLinkLife {
		var a struct {
			List []struct {
				Link string `json:"dlink"`
			} `json:"list"`
		}
		if err := b.ask(ctx, "multimedia", url.Values{"method": {"filemetas"}, "fsids": {"[" + f.Key + "]"}, "dlink": {"1"}}, &a); err != nil {
			return "", err
		}
		if len(a.List) == 0 || a.List[0].Link == "" {
			return "", ErrGone
		}
		l = baiduLink{a.List[0].Link, time.Now()}
		b.mu.Lock()
		if len(b.links) > 200 {
			b.links = map[string]baiduLink{}
		}
		b.links[f.Key] = l
		b.mu.Unlock()
	}
	return l.url + "&access_token=" + url.QueryEscape(b.token()), nil
}

func (b *baidu) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for try := 0; ; try++ {
		u, err := b.link(ctx, f, try > 0)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, u, http.Header{"User-Agent": {baiduAgent}}, from, n)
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

// baiduAsked is the sign-in that was begun last: the token service knows it
// by its cookies.
var baiduAsked struct {
	sync.Mutex
	hc *http.Client
}

// baiduPage is where the user allows it. It ends at the token service, and
// that address is the ticket.
func baiduPage(ctx context.Context) (Page, error) {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	jar, _ := cookiejar.New(nil)
	hc := &http.Client{Transport: client.Transport, Jar: jar, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	var a struct {
		Text any `json:"text"`
	}
	q := url.Values{"client_uid": {""}, "client_key": {""}, "secret_key": {""}, "driver_txt": {"baiduyun_go"}, "server_use": {"true"}}
	code, err := getJSON(ctx, hc, baiduAt.tokens+"/baiduyun/requests?"+q.Encode(), browserAgent, &a)
	if err != nil {
		return Page{}, err
	}
	at, _ := a.Text.(string)
	u, err := url.Parse(at)
	if err != nil || u.Scheme != "https" && u.Hostname() != "127.0.0.1" {
		return Page{}, &Fault{Code: code, Message: "no page to sign in on"}
	}
	form := u.Query()
	form.Set("display", "mobile") // its page for phones
	u.RawQuery = form.Encode()
	baiduAsked.Lock()
	baiduAsked.hc = hc
	baiduAsked.Unlock()
	return Page{URL: u.String(), Ends: baiduAt.tokens + "/baiduyun/callback"}, nil
}

func baiduTicket(ctx context.Context, ticket string) (Secret, error) {
	baiduAsked.Lock()
	hc := baiduAsked.hc
	baiduAsked.hc = nil
	baiduAsked.Unlock()
	if hc == nil || !strings.HasPrefix(ticket, baiduAt.tokens+"/baiduyun/callback?") {
		return nil, drives.ErrSignIn
	}
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, ticket, nil)
	if err != nil {
		return nil, &Fault{Code: 0, Message: "bad address"}
	}
	r.Header.Set("User-Agent", browserAgent)
	resp, err := hc.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return nil, err
	}
	resp.Body.Close()
	_, packed, _ := strings.Cut(resp.Header.Get("Location"), "#")
	if u, err := url.PathUnescape(packed); err == nil {
		packed = u
	}
	b, err := base64.StdEncoding.DecodeString(packed)
	if err != nil {
		b, _ = base64.RawStdEncoding.DecodeString(strings.TrimRight(packed, "="))
	}
	var t struct {
		Access  string `json:"access_token"`
		Refresh string `json:"refresh_token"`
		Error   string `json:"message_err"`
	}
	if json.Unmarshal(b, &t) != nil || t.Refresh == "" {
		return nil, &Fault{Code: resp.StatusCode, Message: strings.TrimSpace("no token " + t.Error)}
	}
	return Secret{"access": t.Access, "refresh": t.Refresh}, nil
}
