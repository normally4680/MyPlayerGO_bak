package clouddrive

import (
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// face answers the WebDAV requests the app makes of a server for one drive.
type face struct {
	drive  Drive
	prefix string // "/dav/quark-1a2b3c4d5e"

	mu   sync.Mutex
	dirs map[string]listing // by path, without slashes around it
}

type listing struct {
	items []Item
	at    time.Time
}

const (
	// listLife is how long a folder's files are known by their paths without
	// asking again; a folder that is opened is always asked for.
	listLife = 30 * time.Minute
	maxDirs  = 300
	// listAgain is how soon a folder that is opened is asked for again: its
	// card, its cover and its page come one after the other.
	listAgain = 20 * time.Second
)

// clean is a name as it can stand in a path.
func clean(name string) string { return strings.ReplaceAll(name, "/", "／") }

func (f *face) list(ctx context.Context, path string, fresh bool) ([]Item, error) {
	f.mu.Lock()
	k, ok := f.dirs[path]
	f.mu.Unlock()
	if ok && !fresh && time.Since(k.at) < listLife {
		return k.items, nil
	}
	dir, err := f.find(ctx, path)
	if err != nil {
		return nil, err
	}
	if !dir.Dir {
		return nil, fs.ErrNotExist
	}
	items, err := f.drive.List(ctx, dir)
	if err != nil {
		return nil, err
	}
	for i := range items {
		items[i].Name = clean(items[i].Name)
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.dirs == nil {
		f.dirs = map[string]listing{}
	}
	if len(f.dirs) >= maxDirs {
		oldest, at := "", time.Now()
		for p, l := range f.dirs {
			if l.at.Before(at) {
				oldest, at = p, l.at
			}
		}
		delete(f.dirs, oldest)
	}
	f.dirs[path] = listing{items, time.Now()}
	return items, nil
}

// find is the file or folder at path.
func (f *face) find(ctx context.Context, path string) (Item, error) {
	if path == "" {
		return f.drive.Root(), nil
	}
	dir, name := "", path
	if i := strings.LastIndex(path, "/"); i >= 0 {
		dir, name = path[:i], path[i+1:]
	}
	for _, fresh := range []bool{false, true} {
		f.mu.Lock()
		k, known := f.dirs[dir]
		f.mu.Unlock()
		if fresh && time.Since(k.at) < 5*time.Second {
			break // it was just read
		}
		items, err := f.list(ctx, dir, fresh || !known)
		if err != nil {
			return Item{}, err
		}
		for _, x := range items {
			if x.Name == name {
				return x, nil
			}
		}
	}
	return Item{}, fs.ErrNotExist
}

// drop forgets the folder path lies in.
func (f *face) drop(path string) {
	dir := path[:max(strings.LastIndex(path, "/"), 0)]
	f.mu.Lock()
	delete(f.dirs, dir)
	f.mu.Unlock()
}

func reply(r *http.Request, code int, h http.Header, body io.ReadCloser, n int64) *http.Response {
	if h == nil {
		h = http.Header{}
	}
	if body == nil {
		body = http.NoBody
	}
	return &http.Response{Status: strconv.Itoa(code) + " " + http.StatusText(code), StatusCode: code, Proto: "HTTP/1.1", ProtoMajor: 1, ProtoMinor: 1, Header: h, Body: body, ContentLength: n, Request: r}
}

// failed is the answer for err: a status where WebDAV has one, else the
// error itself.
func failed(r *http.Request, err error) (*http.Response, error) {
	switch {
	case errors.Is(err, fs.ErrNotExist), errors.Is(err, ErrGone):
		return reply(r, http.StatusNotFound, nil, nil, 0), nil
	case errors.Is(err, ErrBusy):
		return reply(r, http.StatusTooManyRequests, nil, nil, 0), nil
	}
	return nil, err
}

func (f *face) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.Body != nil {
		defer r.Body.Close()
	}
	path := strings.Trim(strings.TrimPrefix(r.URL.Path, f.prefix), "/")
	switch r.Method {
	case "PROPFIND", http.MethodGet, http.MethodHead:
	default: // the drives are read only
		return reply(r, http.StatusForbidden, nil, nil, 0), nil
	}
	x, err := f.find(r.Context(), path)
	if err != nil {
		return failed(r, err)
	}
	if r.Method == "PROPFIND" {
		return f.propfind(r, path, x)
	}
	return f.get(r, path, x)
}

func (f *face) propfind(r *http.Request, path string, x Item) (*http.Response, error) {
	all := []Item{x}
	if x.Dir {
		// Its own answer costs a question, too: whether the sign-in holds.
		f.mu.Lock()
		k, known := f.dirs[path]
		f.mu.Unlock()
		items, err := f.list(r.Context(), path, !known || time.Since(k.at) > listAgain)
		if err != nil {
			return failed(r, err)
		}
		if r.Header.Get("Depth") != "0" {
			all = append(all, items...)
		}
	}
	self := (&url.URL{Path: strings.TrimRight(f.prefix+"/"+path, "/")}).EscapedPath()
	var b strings.Builder
	text := func(s string) { _ = xml.EscapeText(&b, []byte(s)) }
	b.WriteString(`<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:">`)
	for i, x := range all {
		href := self
		if i > 0 {
			href += "/" + url.PathEscape(x.Name)
		}
		if x.Dir {
			href += "/"
		}
		b.WriteString("<D:response><D:href>")
		text(href)
		b.WriteString("</D:href><D:propstat><D:prop><D:displayname>")
		text(x.Name)
		b.WriteString("</D:displayname>")
		if !x.Mod.IsZero() {
			fmt.Fprintf(&b, "<D:getlastmodified>%s</D:getlastmodified>", x.Mod.UTC().Format(http.TimeFormat))
		}
		if x.Dir {
			b.WriteString("<D:resourcetype><D:collection/></D:resourcetype>")
		} else {
			fmt.Fprintf(&b, "<D:getcontentlength>%d</D:getcontentlength><D:resourcetype/>", x.Size)
		}
		b.WriteString("</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>")
	}
	b.WriteString("</D:multistatus>")
	h := http.Header{"Content-Type": {"application/xml; charset=utf-8"}}
	return reply(r, http.StatusMultiStatus, h, io.NopCloser(strings.NewReader(b.String())), int64(b.Len())), nil
}

func (f *face) get(r *http.Request, path string, x Item) (*http.Response, error) {
	if x.Dir {
		return reply(r, http.StatusMethodNotAllowed, nil, nil, 0), nil
	}
	h := http.Header{"Accept-Ranges": {"bytes"}, "Content-Type": {"application/octet-stream"}}
	if !x.Mod.IsZero() {
		h.Set("Last-Modified", x.Mod.UTC().Format(http.TimeFormat))
	}
	from, n, code := int64(0), x.Size, http.StatusOK
	if s := r.Header.Get("Range"); s != "" {
		a, b, ok := span(s, x.Size)
		if !ok {
			h.Set("Content-Range", fmt.Sprintf("bytes */%d", x.Size))
			return reply(r, http.StatusRequestedRangeNotSatisfiable, h, nil, 0), nil
		}
		from, n, code = a, b-a, http.StatusPartialContent
		h.Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", a, b-1, x.Size))
	}
	h.Set("Content-Length", strconv.FormatInt(n, 10))
	if r.Method == http.MethodHead || n == 0 {
		return reply(r, code, h, nil, n), nil
	}
	body, err := f.drive.Open(r.Context(), x, from, n)
	if errors.Is(err, ErrGone) {
		// The folder is known from before: it may have been put there anew.
		f.drop(path)
		again, ferr := f.find(r.Context(), path)
		if ferr != nil {
			return failed(r, ferr)
		}
		if again.ID != x.ID && again.Size == x.Size {
			body, err = f.drive.Open(r.Context(), again, from, n)
		}
	}
	if err != nil {
		return failed(r, err)
	}
	return reply(r, code, h, body, n), nil
}

// span reads a Range header of one range: from a up to b.
func span(s string, size int64) (a, b int64, ok bool) {
	s, ok = strings.CutPrefix(s, "bytes=")
	first, last, dash := strings.Cut(s, "-")
	if !ok || !dash || strings.Contains(s, ",") {
		return 0, 0, false
	}
	if first == "" {
		n, err := strconv.ParseInt(last, 10, 64)
		if err != nil || n <= 0 {
			return 0, 0, false
		}
		return max(size-n, 0), size, size > 0
	}
	a, err := strconv.ParseInt(first, 10, 64)
	if err != nil || a < 0 || a >= size {
		return 0, 0, false
	}
	b = size
	if last != "" {
		n, err := strconv.ParseInt(last, 10, 64)
		if err != nil || n < a {
			return 0, 0, false
		}
		b = min(n+1, size)
	}
	return a, b, true
}
