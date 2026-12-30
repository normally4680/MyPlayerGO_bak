package main

import (
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/clouddrive"
)

// call is one request to a drive.
type call struct {
	w          http.ResponseWriter
	r          *http.Request
	path, home string
	js         func(int, any)
	count      func(string, int64)
}

type entry struct {
	id, name string
	size     int64
	mod      time.Time
	dir      bool
}

// entries are the files of a folder by its number, a part of them.
func (l *lab) entries(c *call, fid string, from, limit int) (part []entry, total int, ok bool) {
	if fid == "" || fid == "-11" || fid == "root" {
		fid = "0"
	}
	c.count("folders", 1)
	dir := l.path(fid)
	es, err := os.ReadDir(dir)
	if err != nil {
		return nil, 0, false
	}
	all := []entry{}
	for _, e := range es {
		fi, err := os.Stat(filepath.Join(dir, e.Name()))
		if err != nil || strings.HasPrefix(e.Name(), ".") {
			continue
		}
		rel, _ := filepath.Rel(l.dir, filepath.Join(dir, e.Name()))
		all = append(all, entry{base64.RawURLEncoding.EncodeToString([]byte(rel)), e.Name(), fi.Size(), fi.ModTime(), fi.IsDir()})
	}
	return all[min(from, len(all)):min(from+limit, len(all))], len(all), true
}

// newLink is a link to a file by its number.
func (l *lab) newLink(c *call, fid string) string {
	c.count("links", 1)
	t := id()
	l.mu.Lock()
	l.links[t] = link{l.path(fid), time.Now()}
	l.mu.Unlock()
	return t
}

func (l *lab) newCode() string {
	t := id()
	l.mu.Lock()
	l.codes[t] = time.Now()
	l.mu.Unlock()
	return t
}

// said says a code was confirmed: by itself, or on its page.
func (l *lab) said(t string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	at, ok := l.codes[t]
	return ok && (l.tickets[t] || l.confirm && time.Since(at) > 4*time.Second)
}

func (l *lab) signIn() string {
	t := id()
	l.mu.Lock()
	l.session[t] = true
	l.mu.Unlock()
	return t
}

func (l *lab) isIn(t string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.session[t]
}

// confirmPage is what a phone opens to say yes to a code.
func (l *lab) confirmPage(c *call, title string) {
	c.w.Header().Set("Content-Type", "text/html; charset=utf-8")
	t := c.r.URL.Query().Get("sid")
	if c.r.URL.Query().Get("yes") != "" {
		l.mu.Lock()
		l.tickets[t] = true
		l.mu.Unlock()
		_, _ = io.WriteString(c.w, "OK")
		return
	}
	fmt.Fprintf(c.w, `<!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1"><style>body{font:17px -apple-system;margin:32px 24px}a{display:block;text-align:center;padding:14px;border-radius:12px;background:#306eff;color:#fff;text-decoration:none}</style></head><body><h2>%s</h2><a role="button" href="%s/page?yes=1&sid=%s">确认登录</a></body></html>`, title, c.home, url.QueryEscape(t))
}

/* ---------- 115 ---------- */

func (l *lab) p115(c *call) {
	q := c.r.URL.Query()
	uid := ""
	if k, err := c.r.Cookie("SEID"); err == nil {
		uid = k.Value
	}
	switch c.path {
	case "/key":
		_, _ = io.WriteString(c.w, l.key.N.Text(16))
		return
	case "/api/1.0/web/1.0/token/":
		t := l.newCode()
		c.js(200, map[string]any{"state": 1, "data": map[string]any{"uid": t, "time": 1, "sign": "s", "qrcode": "https://115.com/scan/dg-" + t}})
		return
	case "/get/status/":
		n := 0
		if l.said(q.Get("uid")) {
			n = 2
		}
		c.js(200, map[string]any{"state": 1, "data": map[string]any{"status": n}})
		return
	}
	if strings.HasPrefix(c.path, "/app/1.0/") {
		c.js(200, map[string]any{"state": 1, "data": map[string]any{"cookie": map[string]string{"UID": "1_A1", "CID": "c", "SEID": l.signIn(), "KID": "k"}}})
		return
	}
	if t, ok := strings.CutPrefix(c.path, "/dl/"); ok {
		l.file(c.w, c.r, t, "115Browser", c.count)
		return
	}
	if !l.isIn(uid) {
		c.js(200, map[string]any{"state": false, "errno": 990001, "error": "请重新登录"})
		return
	}
	switch c.path {
	case "/files":
		from, _ := strconv.Atoi(q.Get("offset"))
		limit, _ := strconv.Atoi(q.Get("limit"))
		part, total, ok := l.entries(c, q.Get("cid"), from, limit)
		if !ok {
			c.js(200, map[string]any{"state": true, "cid": "0", "count": 0, "data": []any{}})
			return
		}
		all := []map[string]any{}
		for _, e := range part {
			m := map[string]any{"n": e.name, "t": strconv.FormatInt(e.mod.Unix(), 10)}
			if e.dir {
				m["cid"] = e.id
			} else {
				m["fid"], m["cid"], m["s"], m["pc"] = e.id, q.Get("cid"), e.size, e.id
			}
			all = append(all, m)
		}
		c.js(200, map[string]any{"state": true, "cid": q.Get("cid"), "count": total, "offset": from, "data": all})
	case "/downurl":
		box := clouddrive.Lab115{Key: l.key}
		text, key := box.Open(c.r.FormValue("data"))
		var in struct {
			Pick string `json:"pickcode"`
		}
		_ = json.Unmarshal(text, &in)
		out, _ := json.Marshal(map[string]any{"1": map[string]any{"url": map[string]any{"url": c.home + "/dl/" + l.newLink(c, in.Pick)}}})
		c.js(200, map[string]any{"state": true, "data": box.Seal(out, key)})
	}
}

/* ---------- 天翼 ---------- */

func (l *lab) tianyi(c *call) {
	q := c.r.URL.Query()
	no := func(code string) { c.js(400, map[string]any{"res_code": code, "res_message": code}) }
	switch c.path {
	case "/page":
		l.confirmPage(c, "天翼云盘")
		return
	case "/family/manage/getQrCodeUUID.action":
		c.js(200, map[string]any{"uuid": c.home + "/page?sid=" + l.newCode()})
		return
	case "/family/manage/qrcodeLoginResult.action":
		at, _ := url.Parse(q.Get("uuid"))
		if at == nil || !l.said(at.Query().Get("sid")) {
			no("QrCodeRollLoginFail")
			return
		}
		c.js(200, map[string]any{"accessToken": l.signIn(), "expiresIn": 2592000})
		return
	case "/family/manage/loginFamilyMerge.action":
		if t := q.Get("e189AccessToken"); l.isIn(t) {
			c.js(200, map[string]any{"res_code": 0, "sessionKey": t, "sessionSecret": "s"})
		} else {
			no("OpenAccountQueryFailed")
		}
		return
	}
	if t, ok := strings.CutPrefix(c.path, "/dl/"); ok {
		l.file(c.w, c.r, t, "Mozilla", c.count)
		return
	}
	if !l.isIn(c.r.Header.Get("SessionKey")) {
		c.js(400, map[string]any{"errorCode": "InvalidSessionKey", "errorMsg": "userSessionBO is null"})
		return
	}
	switch c.path {
	case "/listFiles.action":
		size, _ := strconv.Atoi(q.Get("pageSize"))
		page, _ := strconv.Atoi(q.Get("pageNum"))
		part, total, ok := l.entries(c, q.Get("folderId"), (max(page, 1)-1)*size, size)
		if !ok {
			no("FileNotFound")
			return
		}
		files, folders := []any{}, []any{}
		for _, e := range part {
			m := map[string]any{"id": e.id, "name": e.name, "size": e.size, "lastOpTime": e.mod.In(time.FixedZone("", 8*3600)).Format("2006-01-02 15:04:05")}
			if e.dir {
				folders = append(folders, m)
			} else {
				files = append(files, m)
			}
		}
		c.js(200, map[string]any{"res_code": 0, "fileListAO": map[string]any{"count": total, "fileList": files, "folderList": folders}})
	case "/getFileDownloadUrl.action":
		c.js(200, map[string]any{"res_code": 0, "fileDownloadUrl": c.home + "/dl/" + l.newLink(c, q.Get("fileId")) + "?a=1&amp;b=2"})
	}
}

/* ---------- 123 ---------- */

func (l *lab) p123(c *call) {
	q := c.r.URL.Query()
	js := func(code int, data any) { c.js(200, map[string]any{"code": code, "message": "ok", "data": data}) }
	switch c.path {
	case "/login/user/qr-code/generate":
		js(0, map[string]any{"uniID": l.newCode(), "url": c.home + "/scan"})
		return
	case "/login/user/qr-code/result":
		if l.said(q.Get("uniID")) {
			js(200, map[string]any{"login_type": 7, "token": l.signIn()})
		} else {
			js(0, map[string]any{"loginStatus": 0})
		}
		return
	case "/d":
		c.js(200, map[string]any{"code": 0, "data": map[string]any{"redirect_url": c.home + "/dl/" + q.Get("n")}})
		return
	}
	if t, ok := strings.CutPrefix(c.path, "/dl/"); ok {
		l.file(c.w, c.r, t, "Mozilla", c.count)
		return
	}
	if !l.isIn(strings.TrimPrefix(c.r.Header.Get("Authorization"), "Bearer ")) {
		js(401, nil)
		return
	}
	switch c.path {
	case "/b/api/user/info":
		js(0, map[string]any{"UID": 1})
	case "/b/api/file/list/new":
		page, _ := strconv.Atoi(q.Get("Page"))
		// Its files have numbers; the lab keeps what they stand for.
		fid := q.Get("parentFileId")
		l.mu.Lock()
		if k, ok := l.links["n"+fid]; ok {
			fid = k.path
		}
		l.mu.Unlock()
		part, total, ok := l.entries(c, fid, (max(page, 1)-1)*100, 100)
		if !ok {
			js(5066, nil)
			return
		}
		all := []any{}
		for _, e := range part {
			n := number(e.id)
			l.mu.Lock()
			l.links["n"+strconv.FormatInt(n, 10)] = link{path: e.id}
			l.mu.Unlock()
			kind := 0
			if e.dir {
				kind = 1
			}
			all = append(all, map[string]any{"FileId": n, "FileName": e.name, "Size": e.size, "Type": kind, "Etag": "e", "S3KeyFlag": "1-0", "UpdateAt": e.mod.Format(time.RFC3339)})
		}
		next := "-1"
		if page*100 < total {
			next = "1"
		}
		js(0, map[string]any{"Next": next, "InfoList": all})
	case "/b/api/file/download_info":
		var in struct {
			ID   int64  `json:"fileId"`
			Etag string `json:"etag"`
		}
		_ = json.NewDecoder(c.r.Body).Decode(&in)
		l.mu.Lock()
		fid := l.links["n"+strconv.FormatInt(in.ID, 10)].path
		l.mu.Unlock()
		if in.Etag != "e" || fid == "" {
			js(5066, nil)
			return
		}
		js(0, map[string]any{"DownloadUrl": "https://web.example.invalid/x?params=" + url.QueryEscape(base64.StdEncoding.EncodeToString([]byte(c.home+"/d?n="+l.newLink(c, fid))))})
	}
}

/* ---------- 阿里 ---------- */

func (l *lab) aliyun(c *call) {
	q := c.r.URL.Query()
	no := func(status int, code string) { c.js(status, map[string]any{"code": code, "message": code}) }
	token := func() {
		a, b := l.signIn(), id()
		l.mu.Lock()
		l.tickets[b] = true
		l.mu.Unlock()
		c.js(200, map[string]any{"access_token": a, "refresh_token": b})
	}
	switch c.path {
	case "/page":
		l.confirmPage(c, "阿里云盘")
		return
	case "/alicloud/requests":
		http.SetCookie(c.w, &http.Cookie{Name: "driver_txt", Value: "alicloud_qr", Path: "/"})
		c.js(200, map[string]any{"text": "https://example.invalid/picture", "sid": l.newCode()})
		return
	case "/alicloud/callback":
		if _, err := c.r.Cookie("driver_txt"); err != nil {
			c.js(401, map[string]any{"text": "No Cookies"})
		} else if l.said(q.Get("code")) {
			token()
		} else {
			c.js(403, map[string]any{"text": "WaitLogin"})
		}
		return
	case "/alicloud/renewapi":
		t := q.Get("refresh_ui")
		l.mu.Lock()
		ok := l.tickets[t]
		delete(l.tickets, t)
		l.mu.Unlock()
		if !ok {
			c.js(500, map[string]any{"text": "invalid refresh_token"})
			return
		}
		token()
		return
	}
	if t, ok := strings.CutPrefix(c.path, "/dl/"); ok {
		l.mu.Lock()
		full := l.ali > 0
		if !full {
			l.ali++
		}
		l.mu.Unlock()
		if full {
			c.count("refused", 1)
			c.w.WriteHeader(http.StatusForbidden)
			_, _ = io.WriteString(c.w, "<Error><Code>RequestDeniedByCallback</Code><Message>ExceedMaxConcurrency</Message></Error>")
			return
		}
		defer func() { l.mu.Lock(); l.ali--; l.mu.Unlock() }()
		l.file(c.w, c.r, t, "Mozilla", c.count)
		return
	}
	if !l.isIn(strings.TrimPrefix(c.r.Header.Get("Authorization"), "Bearer ")) {
		no(401, "AccessTokenInvalid")
		return
	}
	var in struct {
		Parent string `json:"parent_file_id"`
		File   string `json:"file_id"`
		Marker string `json:"marker"`
		Limit  int    `json:"limit"`
	}
	_ = json.NewDecoder(c.r.Body).Decode(&in)
	switch c.path {
	case "/adrive/v1.0/user/getDriveInfo":
		c.js(200, map[string]any{"default_drive_id": "2", "resource_drive_id": "1", "backup_drive_id": "2"})
	case "/adrive/v1.0/openFile/list":
		from, _ := strconv.Atoi(in.Marker)
		part, total, ok := l.entries(c, in.Parent, from, in.Limit)
		if !ok {
			no(404, "NotFound.File")
			return
		}
		all, next := []any{}, ""
		for _, e := range part {
			kind := "file"
			if e.dir {
				kind = "folder"
			}
			all = append(all, map[string]any{"file_id": e.id, "name": e.name, "size": e.size, "type": kind, "updated_at": e.mod.UTC().Format(time.RFC3339)})
		}
		if from+in.Limit < total {
			next = strconv.Itoa(from + in.Limit)
		}
		c.js(200, map[string]any{"items": all, "next_marker": next})
	case "/adrive/v1.0/openFile/getDownloadUrl":
		c.js(200, map[string]any{"url": c.home + "/dl/" + l.newLink(c, in.File)})
	}
}
