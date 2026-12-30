// Written after the source of OpenList v4.2.10, drivers/thunder and
// drivers/pikpak: the signature and the second token follow them.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"bytes"
	"context"
	"crypto/md5"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// 迅雷 and PikPak are one service under two names. Somebody signs in by a code:
// 迅雷's app reads it, PikPak's leads to a page of theirs. The service gives a
// token for that, and never tells a password. Besides the token it wants a
// second one that a signed question brings, for some minutes each.
type xbaseSite struct {
	accounts, files string
	client          string
	version, pack   string
	salts           []string // the signature: MD5 over MD5, with one of these each
	agent           string   // for questions
	reader          string   // for files
	// stale10: the code 10 is an ended token here, and elsewhere a request
	// too many.
	stale10 bool
}

var xbaseSites = map[string]*xbaseSite{
	"thunder": {
		accounts: "https://xluser-ssl.xunlei.com", files: "https://api-pan.xunlei.com/drive/v1/files",
		client: "Xp6vsxz_7IYVw2BB", version: "8.31.0.9726", pack: "com.xunlei.downloadprovider",
		salts: []string{
			"9uJNVj/wLmdwKrJaVj/omlQ", "Oz64Lp0GigmChHMf/6TNfxx7O9PyopcczMsnf", "Eb+L7Ce+Ej48u", "jKY0", "ASr0zCl6v8W4aidjPK5KHd1Lq3t+vBFf41dqv5+fnOd",
			"wQlozdg6r1qxh0eRmt3QgNXOvSZO6q/GXK", "gmirk+ciAvIgA/cxUUCema47jr/YToixTT+Q6O", "5IiCoM9B1/788ntB", "P07JH0h6qoM6TSUAK2aL9T5s2QBVeY9JWvalf", "+oK0AN",
		},
		agent:   "ANDROID-com.xunlei.downloadprovider/8.31.0.9726 netWorkType/5G appid/40 deviceName/Xiaomi_M2004j7ac deviceModel/M2004J7AC OSVersion/12 protocolVersion/301 platformVersion/10 sdkVersion/512000 Oauth2Client/0.9 (Linux 4_14_186-perf-gddfs8vbb238b) (JAVA 0)",
		reader:  "Dalvik/2.1.0 (Linux; U; Android 12; M2004J7AC Build/SP1A.210812.016)",
		stale10: true,
	},
	"pikpak": {
		accounts: "https://user.mypikpak.net", files: "https://api-drive.mypikpak.net/drive/v1/files",
		client: "YUMx5nI8ZU8Ap8pm", version: "2.0.0", pack: "mypikpak.com",
		salts: []string{
			"C9qPpZLN8ucRTaTiUMWYS9cQvWOE", "+r6CQVxjzJV6LCV", "F", "pFJRC", "9WXYIDGrwTCz2OiVlgZa90qpECPD6olt", "/750aCr4lm/Sly/c", "RB+DT/gZCrbV", "",
			"CyLsf7hdkIRxRm215hl", "7xHvLi2tOYP0Y92b", "ZGTXXxu8E/MIWaEDB+Sm/", "1UI3", "E7fP5Pfijd+7K+t6Tg/NhuLq0eEUVChpJSkrKxpO", "ihtqpG6FMt65+Xk+tWUH2", "NhXXU9rg4XXdzo7u5o",
		},
		agent:  browserAgent,
		reader: browserAgent,
	},
}

func init() {
	for id, site := range xbaseSites {
		kinds[id] = kind{
			open: func(s Secret, save func(Secret)) Drive {
				return &xbase{site: site, save: save, access: s["access"], refresh: s["refresh"], device: s["device"], user: s["user"], links: map[string]xbaseLink{}}
			},
			signIn: site.signIn,
		}
	}
}

// What the service says of a request.
const (
	xbaseShield  = 9    // the second token has ended
	xbaseAborted = 10   // see stale10
	xbaseNoToken = 16   // so has the first
	xbasePending = 4050 // a code nobody has confirmed yet
	xbaseTaken   = 4126 // the token to renew with is worth nothing any more
)

type xbaseTokens struct {
	Access  string `json:"access_token"`
	Refresh string `json:"refresh_token"`
	User    string `json:"sub"`
	UserID  string `json:"user_id"`
}

func (t xbaseTokens) user() string {
	if t.UserID != "" {
		return t.UserID
	}
	return t.User
}

// ask puts one question. A refusal is a Fault with the service's own code.
func (s *xbaseSite) ask(ctx context.Context, method, at, device string, h http.Header, in, out any) error {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(b)
	}
	r, err := http.NewRequestWithContext(ctx, method, at, body)
	if err != nil {
		return &Fault{Code: 0, Message: "bad address"}
	}
	for k, v := range h {
		r.Header[k] = v
	}
	if in != nil {
		r.Header.Set("Content-Type", "application/json")
	}
	r.Header.Set("Accept", "application/json")
	r.Header.Set("User-Agent", s.agent)
	r.Header.Set("X-Device-Id", device)
	r.Header.Set("X-Client-Id", s.client)
	r.Header.Set("X-Client-Version", s.version)
	resp, err := client.Do(r)
	if err != nil {
		var ue *url.Error
		if errors.As(err, &ue) {
			err = ue.Err
		}
		return err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 32<<20))
	if err != nil {
		return err
	}
	var e struct {
		Error string `json:"error"`
		Code  int    `json:"error_code"`
		Text  string `json:"error_description"`
	}
	bad := json.Unmarshal(b, &e) != nil
	switch {
	case resp.StatusCode == http.StatusTooManyRequests:
		return ErrBusy
	case !bad && (e.Code != 0 || e.Error != ""):
		if e.Text == "" {
			e.Text = e.Error
		}
		return &Fault{Code: e.Code, Message: e.Text}
	case bad || resp.StatusCode >= 400:
		return &Fault{Code: resp.StatusCode, Message: "HTTP " + strconv.Itoa(resp.StatusCode)}
	}
	if out == nil {
		return nil
	}
	return json.Unmarshal(b, out)
}

func faultCode(err error) int {
	var f *Fault
	if errors.As(err, &f) {
		return f.Code
	}
	return 0
}

/* ---------- Folders and files ---------- */

type xbase struct {
	site   *xbaseSite
	save   func(Secret)
	device string

	renewing sync.Mutex // one at a time: the token works once
	mu       sync.Mutex
	access   string
	refresh  string
	user     string
	shield   string // the second token
	until    time.Time
	links    map[string]xbaseLink
}

type xbaseLink struct {
	url string
	at  time.Time
}

// xbaseLinkLife is how long a link is used without asking for a new one; one
// that ended before is noticed when it is refused.
const xbaseLinkLife = time.Hour

func (x *xbase) Root() Item { return Item{Dir: true} }

// renew gets new tokens in place of old, unless somebody has.
func (x *xbase) renew(ctx context.Context, old string) error {
	x.renewing.Lock()
	defer x.renewing.Unlock()
	x.mu.Lock()
	now, with := x.access, x.refresh
	x.mu.Unlock()
	if now != old {
		return nil
	}
	if with == "" {
		return drives.ErrSignIn
	}
	// Not broken off with the request that needed it: the answer is the only
	// copy of the next token.
	var t xbaseTokens
	err := x.site.ask(context.WithoutCancel(ctx), http.MethodPost, x.site.accounts+"/v1/auth/token", x.device, nil,
		map[string]string{"client_id": x.site.client, "grant_type": "refresh_token", "refresh_token": with}, &t)
	switch faultCode(err) {
	case xbaseTaken, xbaseNoToken:
		return drives.ErrSignIn
	}
	if err != nil {
		return err
	}
	if t.Access == "" || t.Refresh == "" {
		return &Fault{Code: 0, Message: "the token wasn't renewed"}
	}
	x.mu.Lock()
	x.access, x.refresh = t.Access, t.Refresh
	if t.user() != "" {
		x.user = t.user()
	}
	s := Secret{"access": x.access, "refresh": x.refresh, "device": x.device, "user": x.user}
	x.mu.Unlock()
	if x.save != nil {
		x.save(s)
	}
	return nil
}

func md5Hex(s string) string { h := md5.Sum([]byte(s)); return hex.EncodeToString(h[:]) }

// sign is the signature of a question for the second token.
func (s *xbaseSite) sign(device, at string) string {
	sum := s.client + s.version + s.pack + device + at
	for _, salt := range s.salts {
		sum = md5Hex(sum + salt)
	}
	return "1." + sum
}

// guard gets the second token for a request (method and path), unless the one
// that is there is good; not is one that was refused.
func (x *xbase) guard(ctx context.Context, method, path, not string) (string, error) {
	x.mu.Lock()
	now, until, user := x.shield, x.until, x.user
	x.mu.Unlock()
	if now != "" && now != not && time.Now().Before(until) {
		return now, nil
	}
	at := strconv.FormatInt(time.Now().UnixMilli(), 10)
	var a struct {
		Token   string `json:"captcha_token"`
		Expires int    `json:"expires_in"`
		URL     string `json:"url"`
	}
	err := x.site.ask(ctx, http.MethodPost, x.site.accounts+"/v1/shield/captcha/init", x.device, nil, map[string]any{
		"client_id": x.site.client, "action": method + ":" + path, "device_id": x.device, "captcha_token": now,
		"meta": map[string]string{"client_version": x.site.version, "package_name": x.site.pack, "user_id": user, "timestamp": at, "captcha_sign": x.site.sign(x.device, at)},
	}, &a)
	if err != nil {
		return "", err
	}
	if a.Token == "" || a.URL != "" {
		return "", ErrBusy // it wants to see a person first
	}
	x.mu.Lock()
	x.shield, x.until = a.Token, time.Now().Add(time.Duration(max(a.Expires-30, 30))*time.Second)
	x.mu.Unlock()
	return a.Token, nil
}

// get asks for something of the drive. path goes after its files' address.
func (x *xbase) get(ctx context.Context, path string, q url.Values, out any) error {
	at, err := url.Parse(x.site.files + path)
	if err != nil {
		return &Fault{Code: 0, Message: "bad address"}
	}
	action := at.Path
	at.RawQuery = q.Encode()
	renewed, refused := false, ""
	for {
		x.mu.Lock()
		access := x.access
		x.mu.Unlock()
		shield, err := x.guard(ctx, http.MethodGet, action, refused)
		if err != nil {
			return err
		}
		err = x.site.ask(ctx, http.MethodGet, at.String(), x.device, http.Header{"Authorization": {"Bearer " + access}, "X-Captcha-Token": {shield}}, nil, out)
		code := faultCode(err)
		switch {
		case err == nil:
			return nil
		case code == xbaseShield && refused == "":
			refused = shield
		case code == xbaseShield:
			return ErrBusy
		case code == xbaseNoToken, code == http.StatusUnauthorized, code == 4121, code == 4122, code == xbaseAborted && x.site.stale10:
			if renewed {
				if code == xbaseAborted {
					return ErrBusy
				}
				return drives.ErrSignIn
			}
			if err := x.renew(ctx, access); err != nil {
				return err
			}
			renewed = true
		case code == xbaseAborted:
			return ErrBusy
		case code == 5, code == http.StatusNotFound:
			return ErrGone
		default:
			return err
		}
	}
}

func (x *xbase) Check(ctx context.Context) error {
	return x.get(ctx, "", xbaseList("", "", 1), nil)
}

func xbaseList(dir, page string, n int) url.Values {
	return url.Values{"parent_id": {dir}, "page_token": {page}, "limit": {strconv.Itoa(n)}, "with_audit": {"true"}, "filters": {`{"phase":{"eq":"PHASE_TYPE_COMPLETE"},"trashed":{"eq":false}}`}}
}

func (x *xbase) List(ctx context.Context, dir Item) ([]Item, error) {
	items := []Item{}
	for page := ""; ; {
		var a struct {
			Next  string `json:"next_page_token"`
			Files []struct {
				Kind string    `json:"kind"`
				ID   string    `json:"id"`
				Name string    `json:"name"`
				Size string    `json:"size"`
				Mod  time.Time `json:"modified_time"`
			} `json:"files"`
		}
		if err := x.get(ctx, "", xbaseList(dir.ID, page, 100), &a); err != nil {
			return nil, err
		}
		for _, f := range a.Files {
			n, _ := strconv.ParseInt(f.Size, 10, 64)
			items = append(items, Item{ID: f.ID, Name: f.Name, Size: n, Mod: f.Mod, Dir: f.Kind == "drive#folder"})
		}
		if a.Next == "" || a.Next == page {
			return items, nil
		}
		page = a.Next
	}
}

func (x *xbase) link(ctx context.Context, id string, fresh bool) (string, error) {
	x.mu.Lock()
	l, ok := x.links[id]
	x.mu.Unlock()
	if ok && !fresh && time.Since(l.at) < xbaseLinkLife {
		return l.url, nil
	}
	var a struct {
		Link string `json:"web_content_link"`
	}
	if err := x.get(ctx, "/"+url.PathEscape(id), url.Values{"usage": {"FETCH"}}, &a); err != nil {
		return "", err
	}
	if a.Link == "" {
		return "", ErrGone
	}
	x.mu.Lock()
	if len(x.links) > 200 {
		x.links = map[string]xbaseLink{}
	}
	x.links[id] = xbaseLink{a.Link, time.Now()}
	x.mu.Unlock()
	return a.Link, nil
}

func (x *xbase) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for try := 0; ; try++ {
		u, err := x.link(ctx, f.ID, try > 0)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, u, http.Header{"User-Agent": {x.site.reader}}, from, n)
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

func (s *xbaseSite) signIn(ctx context.Context, show func(Code)) (Secret, error) {
	var id [16]byte
	_, _ = rand.Read(id[:])
	device := hex.EncodeToString(id[:])
	for {
		var c struct {
			Device string `json:"device_code"`
			Page   string `json:"verification_uri_complete"`
			Short  string `json:"short_uri_complete"` // for its app
			Every  int    `json:"interval"`
			Life   int    `json:"expires_in"`
		}
		if err := s.ask(ctx, http.MethodPost, s.accounts+"/v1/auth/device/code", device, nil, map[string]string{"client_id": s.client, "scope": "user pan"}, &c); err != nil {
			return nil, err
		}
		text := c.Short
		if text == "" {
			text = c.Page
		}
		if c.Device == "" || text == "" {
			return nil, &Fault{Code: 0, Message: "no code to scan"}
		}
		show(Code{Text: text})
		t, err := s.wait(ctx, device, c.Device, time.Duration(max(c.Every, 1))*time.Second, time.Duration(max(c.Life, 60))*time.Second)
		if err != nil {
			return nil, err
		}
		if t != nil {
			return Secret{"access": t.Access, "refresh": t.Refresh, "device": device, "user": t.user()}, nil
		}
	}
}

// xbasePoll shortens the time between two questions, in tests.
var xbasePoll = time.Duration(0)

// wait asks until the code was confirmed; nil when it ran out. The service
// goes on calling that one unconfirmed. It is asked once more before a code is
// given up: the app may have been away while somebody confirmed it.
func (s *xbaseSite) wait(ctx context.Context, device, code string, every, life time.Duration) (*xbaseTokens, error) {
	if xbasePoll > 0 {
		every = xbasePoll
	}
	begin := time.Now()
	for fails := 0; ; {
		if err := pause(ctx, every); err != nil {
			return nil, err
		}
		over := time.Since(begin) > life
		var t xbaseTokens
		err := s.ask(ctx, http.MethodPost, s.accounts+"/v1/auth/token", device, nil,
			map[string]string{"client_id": s.client, "grant_type": "urn:ietf:params:oauth:grant-type:device_code", "device_code": code}, &t)
		var refused *Fault
		switch {
		case ctx.Err() != nil:
			return nil, ctx.Err()
		case err == nil && t.Access != "" && t.Refresh != "":
			return &t, nil
		case faultCode(err) == xbasePending:
			if fails = 0; over {
				return nil, nil
			}
		case errors.As(err, &refused) && refused.Code != 0 && refused.Code < 500:
			return nil, nil // turned down: another
		default: // the network was away for a moment
			if fails++; fails > 8 {
				if err == nil {
					err = &Fault{Code: 0, Message: "no token"}
				}
				return nil, err
			}
		}
	}
}
