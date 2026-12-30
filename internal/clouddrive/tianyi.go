// Written after the source of OpenList v4.2.10, drivers/189_tv: the signatures
// and the session follow it.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"context"
	"crypto/hmac"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// 天翼云盘 as its app for televisions speaks: a code leads to a page of theirs
// on the phone, and gives a token. With that comes a session, a key and what
// to sign each question with; it ends by itself and is asked for again.
type tianyiSite struct{ api string }

var tianyiAt = &tianyiSite{api: "https://api.cloud.189.cn"}

const (
	tianyiKey    = "600100885"
	tianyiSecret = "fe5734c74c2f96a38157f420b32dc995"
	tianyiAgent  = "EcloudTV/6.5.5 (PJX110; unknown; home02) Android/35"
)

var tianyiDevice = url.Values{"clientType": {"FAMILY_TV"}, "version": {"6.5.5"}, "channelId": {"home02"}, "clientSn": {"unknown"}, "model": {"PJX110"},
	"osFamily": {"Android"}, "osVersion": {"35"}, "networkAccessMode": {"WIFI"}, "telecomsOperator": {"46011"}}

func init() {
	kinds["tianyi"] = kind{
		open: func(s Secret, _ func(Secret)) Drive {
			return &tianyi{token: s["token"], links: map[string]tianyiLink{}}
		},
		signIn: tianyiSignIn,
	}
}

type tianyi struct {
	token string

	opening sync.Mutex // one session at a time
	mu      sync.Mutex
	key     string
	secret  string
	links   map[string]tianyiLink
}

type tianyiLink struct {
	url string
	at  time.Time
}

// tianyiLinkLife is how long a link is used without asking for a new one; one
// that ended before is noticed when it is refused.
const tianyiLinkLife = time.Hour

// tianyiFault is a refusal: the service names its reasons in letters.
type tianyiFault struct{ code, text string }

func (f *tianyiFault) Error() string { return f.code + ": " + f.text }

func tianyiSum(secret, what string) string {
	m := hmac.New(sha1.New, []byte(secret))
	m.Write([]byte(what))
	return strings.ToUpper(hex.EncodeToString(m.Sum(nil)))
}

func tianyiAsk(ctx context.Context, path string, q url.Values, h http.Header, out any) error {
	ctx, cancel := context.WithTimeout(ctx, askLimit)
	defer cancel()
	all := maps.Clone(tianyiDevice)
	maps.Copy(all, q)
	r, err := http.NewRequestWithContext(ctx, http.MethodGet, tianyiAt.api+path+"?"+all.Encode(), nil)
	if err != nil {
		return &Fault{Code: 0, Message: "bad address"}
	}
	r.Header = h
	r.Header.Set("X-Request-ID", newID())
	r.Header.Set("Accept", "application/json;charset=UTF-8")
	r.Header.Set("User-Agent", tianyiAgent)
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
		Code  any    `json:"res_code"` // 0, or letters
		Text  string `json:"res_message"`
		Code2 string `json:"errorCode"`
		Text2 string `json:"errorMsg"`
		Code3 string `json:"code"`
		Text3 string `json:"message"`
	}
	if json.Unmarshal(b, &e) != nil {
		return &Fault{Code: resp.StatusCode, Message: "HTTP " + strconv.Itoa(resp.StatusCode)}
	}
	code := ""
	if e.Code != nil {
		code = strings.TrimSuffix(fmt.Sprint(e.Code), ".0")
	}
	switch {
	case resp.StatusCode == http.StatusTooManyRequests:
		return ErrBusy
	case resp.StatusCode >= 500: // its own trouble, no refusal
		return &Fault{Code: resp.StatusCode, Message: "HTTP " + strconv.Itoa(resp.StatusCode)}
	case code != "" && code != "0":
		return &tianyiFault{code, e.Text}
	case e.Code2 != "":
		return &tianyiFault{e.Code2, e.Text2}
	case e.Code3 != "" && e.Code3 != "SUCCESS":
		return &tianyiFault{e.Code3, e.Text3}
	case resp.StatusCode >= 400:
		return &Fault{Code: resp.StatusCode, Message: "HTTP " + strconv.Itoa(resp.StatusCode)}
	}
	return json.Unmarshal(b, out)
}

// tianyiAsApp asks as the app itself, before anybody is signed in.
func tianyiAsApp(ctx context.Context, path string, q url.Values, out any) error {
	at := strconv.FormatInt(time.Now().UnixMilli(), 10)
	return tianyiAsk(ctx, path, q, http.Header{"Timestamp": {at}, "Appkey": {tianyiKey},
		"Appsignature": {tianyiSum(tianyiSecret, "AppKey="+tianyiKey+"&Operate=GET&RequestURI="+path+"&Timestamp="+at)}}, out)
}

// session is the key and its secret; not is a key that was refused.
func (t *tianyi) session(ctx context.Context, not string) (key, secret string, err error) {
	t.opening.Lock()
	defer t.opening.Unlock()
	t.mu.Lock()
	key, secret = t.key, t.secret
	t.mu.Unlock()
	if key != "" && key != not {
		return key, secret, nil
	}
	if t.token == "" {
		return "", "", drives.ErrSignIn
	}
	var a struct {
		Key    string `json:"sessionKey"`
		Secret string `json:"sessionSecret"`
	}
	err = tianyiAsApp(ctx, "/family/manage/loginFamilyMerge.action", url.Values{"e189AccessToken": {t.token}}, &a)
	var refused *tianyiFault
	if errors.As(err, &refused) { // its text repeats the token
		return "", "", drives.ErrSignIn
	}
	if err != nil {
		return "", "", err
	}
	if a.Key == "" || a.Secret == "" {
		return "", "", drives.ErrSignIn
	}
	t.mu.Lock()
	t.key, t.secret = a.Key, a.Secret
	t.mu.Unlock()
	return a.Key, a.Secret, nil
}

func (t *tianyi) ask(ctx context.Context, path string, q url.Values, out any) error {
	for not := ""; ; {
		key, secret, err := t.session(ctx, not)
		if err != nil {
			return err
		}
		date := time.Now().UTC().Format(http.TimeFormat)
		err = tianyiAsk(ctx, path, q, http.Header{"Date": {date}, "Sessionkey": {key},
			"Signature": {tianyiSum(secret, "SessionKey="+key+"&Operate=GET&RequestURI="+path+"&Date="+date)}}, out)
		var refused *tianyiFault
		if !errors.As(err, &refused) {
			return err
		}
		switch {
		case refused.code == "InvalidSessionKey", strings.Contains(refused.text, "userSessionBO is null"):
			if not != "" {
				return drives.ErrSignIn
			}
			not = key
		case refused.code == "FileNotFound", refused.code == "ParentNotFound", refused.code == "ErrorFileNotFound":
			return ErrGone
		default:
			return refused
		}
	}
}

func (t *tianyi) Root() Item { return Item{ID: "-11", Dir: true} }

type tianyiFile struct {
	ID   json.RawMessage `json:"id"` // a number, or letters
	Name string          `json:"name"`
	Size int64           `json:"size"`
	Mod  string          `json:"lastOpTime"`
}

func (f tianyiFile) item(dir bool) Item {
	return Item{ID: strings.Trim(string(f.ID), `"`), Name: f.Name, Size: f.Size, Mod: tianyiTime(f.Mod), Dir: dir}
}

func tianyiTime(s string) time.Time {
	s = strings.NewReplacer("\u202f", " ", "\u00a0", " ", " +08", "").Replace(s)
	for _, f := range []string{"2006-01-02 15:04:05", "Jan 2, 2006 3:04:05 PM", "Jan 2, 2006, 3:04:05 PM"} {
		if t, err := time.ParseInLocation(f, s, china); err == nil {
			return t
		}
	}
	return time.Time{}
}

func (t *tianyi) page(ctx context.Context, dir string, page, size int) (folders, files []tianyiFile, err error) {
	var a struct {
		List struct {
			Files   []tianyiFile `json:"fileList"`
			Folders []tianyiFile `json:"folderList"`
		} `json:"fileListAO"`
	}
	err = t.ask(ctx, "/listFiles.action", url.Values{"folderId": {dir}, "fileType": {"0"}, "mediaAttr": {"0"}, "iconOption": {"5"}, "recursive": {"0"},
		"orderBy": {"filename"}, "descending": {"false"}, "pageNum": {strconv.Itoa(page)}, "pageSize": {strconv.Itoa(size)}}, &a)
	return a.List.Folders, a.List.Files, err
}

func (t *tianyi) Check(ctx context.Context) error {
	_, _, err := t.page(ctx, t.Root().ID, 1, 1)
	return err
}

func (t *tianyi) List(ctx context.Context, dir Item) ([]Item, error) {
	const size = 130
	items := []Item{}
	for page := 1; ; page++ {
		folders, files, err := t.page(ctx, dir.ID, page, size)
		if err != nil {
			return nil, err
		}
		for _, f := range folders {
			items = append(items, f.item(true))
		}
		for _, f := range files {
			items = append(items, f.item(false))
		}
		if len(folders)+len(files) < size {
			return items, nil
		}
	}
}

func (t *tianyi) link(ctx context.Context, id string, fresh bool) (string, error) {
	t.mu.Lock()
	l, ok := t.links[id]
	t.mu.Unlock()
	if ok && !fresh && time.Since(l.at) < tianyiLinkLife {
		return l.url, nil
	}
	var a struct {
		URL string `json:"fileDownloadUrl"`
	}
	if err := t.ask(ctx, "/getFileDownloadUrl.action", url.Values{"fileId": {id}, "dt": {"3"}, "flag": {"1"}}, &a); err != nil {
		return "", err
	}
	if a.URL == "" {
		return "", ErrGone
	}
	at := strings.ReplaceAll(a.URL, "&amp;", "&")
	if s, ok := strings.CutPrefix(at, "http://"); ok && !strings.HasPrefix(s, "127.0.0.1:") {
		at = "https://" + s
	}
	t.mu.Lock()
	if len(t.links) > 200 {
		t.links = map[string]tianyiLink{}
	}
	t.links[id] = tianyiLink{at, time.Now()}
	t.mu.Unlock()
	return at, nil
}

func (t *tianyi) Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error) {
	for try := 0; ; try++ {
		u, err := t.link(ctx, f.ID, try > 0)
		if err != nil {
			return nil, err
		}
		body, err := openRange(ctx, u, http.Header{"User-Agent": {browserAgent}}, from, n)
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

var tianyiPoll = 2 * time.Second

// tianyiCodeLife: the service never says that a code has run out.
const tianyiCodeLife = 4 * time.Minute

func tianyiSignIn(ctx context.Context, show func(Code)) (Secret, error) {
	for {
		var c struct {
			Page string `json:"uuid"`
		}
		if err := tianyiAsApp(ctx, "/family/manage/getQrCodeUUID.action", nil, &c); err != nil {
			return nil, err
		}
		if c.Page == "" {
			return nil, &Fault{Code: 0, Message: "no code to scan"}
		}
		show(Code{Text: c.Page})
		begin := time.Now()
		for fails, over := 0, false; !over; {
			if err := pause(ctx, tianyiPoll); err != nil {
				return nil, err
			}
			over = time.Since(begin) > tianyiCodeLife // once more, then another
			var a struct {
				Token string `json:"accessToken"`
			}
			err := tianyiAsApp(ctx, "/family/manage/qrcodeLoginResult.action", url.Values{"uuid": {c.Page}}, &a)
			var waits *tianyiFault
			switch {
			case ctx.Err() != nil:
				return nil, ctx.Err()
			case err == nil && a.Token != "":
				return Secret{"token": a.Token}, nil
			case errors.As(err, &waits):
				fails = 0
			default:
				if fails++; fails > 8 {
					if err == nil {
						err = &Fault{Code: 0, Message: "no token"}
					}
					return nil, err
				}
			}
		}
	}
}
