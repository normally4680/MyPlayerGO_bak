package vfs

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

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// Playing from 飞牛影视: the original file, by ranges. The server wants its
// token in a header, so the player reads through the gateway, and neither a
// page nor the history ever has a token to keep.

const (
	fnRangePath  = fnAPI + "/media/range/"
	fnAnyVersion = "default" // the version the server picks
)

// fnStreamAddr is the address an item goes by in the pages and the history:
// the server's own of the file, with the item it belongs to. media "": the
// version the server picks (the lists don't name one).
func fnStreamAddr(srv store.MountServer, itemID, media string) string {
	return fnBase(srv) + fnRangePath + url.PathEscape(firstNonEmptyStr(media, fnAnyVersion)) + "?item=" + url.QueryEscape(itemID)
}

func fnStreamIDs(addr string) (item, media string, ok bool) {
	u, err := url.Parse(addr)
	if err != nil {
		return "", "", false
	}
	_, media, ok = strings.Cut(u.Path, fnRangePath)
	if item = u.Query().Get("item"); !ok || item == "" || media == "" || strings.Contains(media, "/") {
		return "", "", false
	}
	if media == fnAnyVersion {
		media = ""
	}
	return item, media, true
}

const fnGatePath = "/stream/feiniu/"

// FeiniuPlayable turns the address of an item (fnStreamAddr) into the
// gateway's, of one version. ok is false for any other address.
func FeiniuPlayable(srv store.MountServer, gw, addr string) (play string, ok bool, err error) {
	if srv.Protocol != Feiniu || !OnHTTPServer(srv, addr) {
		return "", false, nil
	}
	item, media, ok := fnStreamIDs(addr)
	if !ok {
		return "", false, nil
	}
	if media == "" {
		info, err := fnPlayInfoOf(srv, item, "")
		if err != nil {
			return "", true, err
		}
		if media = info.MediaGUID; media == "" {
			return "", true, &UserError{Message: i18n.T("vfs.err.fnNoFile")}
		}
	}
	return gw + fnGatePath + url.PathEscape(srv.ID) + "/" + url.PathEscape(media) + "?item=" + url.QueryEscape(item), true, nil
}

// fnGateIDs reads the item and version out of the gateway's address.
func fnGateIDs(play string) (item, media string) {
	u, err := url.Parse(play)
	if err != nil || !strings.HasPrefix(u.Path, fnGatePath) {
		return "", ""
	}
	return u.Query().Get("item"), u.Path[strings.LastIndexByte(u.Path, '/')+1:]
}

func fnPlayInfoOf(srv store.MountServer, itemID, media string) (fnPlayInfo, error) {
	body := map[string]any{"item_guid": itemID}
	if media != "" {
		body["media_guid"] = media
	}
	var info fnPlayInfo
	err := fnPost(srv, "/play/info", body, &info)
	return info, err
}

func fnStreamsOf(ctx context.Context, srv store.MountServer, itemID string) (fnStreams, error) {
	var st fnStreams
	err := fnDo(ctx, srv, fnRequest{method: http.MethodGet, path: "/stream/list/" + url.PathEscape(itemID), slow: true}, &st)
	return st, err
}

/* ---------- The file ---------- */

// fnLink is where a file on a cloud drive (or behind a .strm) is read from.
type fnLink struct {
	url    string // the drive's own address
	header http.Header
	index  int // or the NAS fetches this one of the drive's links
	until  time.Time
}

var fnLinks sync.Map // mbKey + version -> fnLink

// fnOpen asks for a file of the server, with the ranges of h. Files on the
// NAS it hands out itself; one on a cloud drive it may only know the link of.
func fnOpen(ctx context.Context, srv store.MountServer, method, media string, h http.Header) (*http.Response, error) {
	key := mbKey(srv) + "\x00" + media
	if v, ok := fnLinks.Load(key); ok && time.Now().Before(v.(fnLink).until) {
		if resp, err := fnOpenLink(ctx, srv, method, media, h, v.(fnLink)); err == nil {
			return resp, nil
		}
		fnLinks.Delete(key)
	}
	resp, nasErr := fnOpenNAS(ctx, srv, method, media, h, nil)
	if nasErr == nil || ctx.Err() != nil {
		return resp, nasErr
	}
	links, err := fnLinksOf(ctx, srv, media)
	if err != nil {
		return nil, nasErr // what the file itself said
	}
	for _, l := range links {
		if resp, err := fnOpenLink(ctx, srv, method, media, h, l); err == nil {
			fnLinks.Store(key, l)
			return resp, nil
		}
	}
	return nil, nasErr
}

// fnOpenNAS reads the file through the NAS.
func fnOpenNAS(ctx context.Context, srv store.MountServer, method, media string, h http.Header, q map[string]string) (*http.Response, error) {
	var out *http.Response
	err := fnWith(ctx, srv, func(tok string) error {
		r := fnRequest{method: method, path: fnRangePath + url.PathEscape(media), query: q, header: h, stream: true, raw: true}
		resp, err := fnSend(ctx, srv, r, tok)
		if err != nil {
			return err
		}
		if resp.StatusCode == http.StatusRequestedRangeNotSatisfiable && h.Get("Range") == "bytes=0-" {
			resp.Body.Close()
			r.header = nil // the whole file, then
			if resp, err = fnSend(ctx, srv, r, tok); err != nil {
				return err
			}
		}
		if to, err := resp.Location(); err == nil && resp.StatusCode < 400 && isHTTP(to.String()) {
			// Sent on to where the file lies.
			resp.Body.Close()
			out, err = fnOpenLink(ctx, srv, method, media, h, fnLink{url: to.String(), header: http.Header{"User-Agent": {fnUA(srv)}}})
			return err
		}
		if err := fnNoFile(resp); err != nil {
			resp.Body.Close()
			return err
		}
		out = resp
		return nil
	})
	return out, err
}

// fnNoFile: the answer is an error, or words about one instead of a film.
func fnNoFile(resp *http.Response) error {
	kind, _, _ := strings.Cut(resp.Header.Get("Content-Type"), ";")
	words := kind == "application/json" || kind == "text/html"
	if resp.StatusCode < 300 && !words || resp.StatusCode == http.StatusRequestedRangeNotSatisfiable {
		return nil
	}
	var a fnAnswer
	b, _ := io.ReadAll(io.LimitReader(resp.Body, 64<<10))
	_ = json.Unmarshal(b, &a)
	return fnRefusal(resp.StatusCode, a)
}

// fnLinksOf asks for a cloud drive's links to the file, the original first.
func fnLinksOf(ctx context.Context, srv store.MountServer, media string) ([]fnLink, error) {
	ua := fnUA(srv)
	var out struct {
		Header map[string]fnTexts `json:"header"`
		Drive  *struct {
			Type pxInt `json:"cloud_storage_type"`
		} `json:"cloud_storage_info"`
		Links []struct {
			URL     string  `json:"url"`
			M3U8    pxBool  `json:"is_m3u8"`
			Expires pxFloat `json:"expired_at"`
		} `json:"direct_link_qualities"`
	}
	body := map[string]any{
		"media_guid": media, "level": 1, "ip": fnMD5(srv.ID + srv.Username), // a name for who asks
		"header": map[string]any{"User-Agent": []string{ua}},
	}
	if err := fnDo(ctx, srv, fnRequest{method: http.MethodPost, path: "/stream", body: body, slow: true}, &out); err != nil {
		return nil, err
	}
	h := http.Header{"User-Agent": {ua}}
	for k, v := range out.Header {
		switch http.CanonicalHeaderKey(k) {
		case "User-Agent":
			if len(v) > 0 {
				h.Set("User-Agent", v[0])
			}
		case "Cookie":
			if len(v) > 0 {
				h.Set("Cookie", strings.Join(v, "; "))
			}
		}
	}
	var own, nas []fnLink
	for i, l := range out.Links {
		if !isHTTP(l.URL) || bool(l.M3U8) {
			continue // a converted picture
		}
		until := fnExpires(float64(l.Expires), time.Now())
		own = append(own, fnLink{url: l.URL, header: h, until: until})
		nas = append(nas, fnLink{index: i, until: until})
	}
	// Baidu (1) and Quark (4) hold a single reader down: the NAS knows how to
	// read them, as its own page has it do.
	if out.Drive != nil && (out.Drive.Type == 1 || out.Drive.Type == 4) {
		return append(nas, own...), nil
	}
	return append(own, nas...), nil
}

// fnExpires is until when a link is kept. Some versions of the server give
// the seconds that are left, others the time.
func fnExpires(v float64, now time.Time) time.Time {
	most := now.Add(30 * time.Minute)
	var at time.Time
	switch {
	case v <= 0:
		return now.Add(5 * time.Minute)
	case v < 1e9:
		at = now.Add(time.Duration(v) * time.Second)
	case v < 1e12:
		at = time.Unix(int64(v), 0)
	default:
		at = time.UnixMilli(int64(v))
	}
	if at = at.Add(-time.Minute); at.After(most) {
		return most
	}
	return at
}

func fnOpenLink(ctx context.Context, srv store.MountServer, method, media string, h http.Header, l fnLink) (*http.Response, error) {
	if l.url == "" {
		return fnOpenNAS(ctx, srv, method, media, h, map[string]string{"direct_link_quality_index": strconv.Itoa(l.index)})
	}
	req, err := http.NewRequestWithContext(ctx, method, l.url, nil)
	if err != nil {
		return nil, err
	}
	for _, from := range []http.Header{h, l.header} {
		for k, v := range from {
			req.Header[k] = v
		}
	}
	// Neither the server's token nor its rule for certificates goes along.
	resp, err := streamStrict.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode >= 400 && resp.StatusCode != http.StatusRequestedRangeNotSatisfiable {
		resp.Body.Close()
		return nil, httpStatusErr(resp.StatusCode, Feiniu)
	}
	return resp, nil
}

// handleFeiniu serves /stream/feiniu/<server>/<version>.
func (g *Gateway) handleFeiniu(w http.ResponseWriter, r *http.Request) {
	id, media, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, fnGatePath), "/")
	srv, ok := g.findServer(id)
	if !ok || srv.Protocol != Feiniu || media == "" || strings.Contains(media, "/") || r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.NotFound(w, r)
		return
	}
	h := http.Header{}
	for _, k := range []string{"Range", "If-Range"} {
		if v := r.Header.Get(k); v != "" {
			h.Set(k, v)
		}
	}
	resp, err := fnOpen(r.Context(), srv, r.Method, media, h)
	if err != nil {
		code := http.StatusBadGateway
		if IsNotFound(err) {
			code = http.StatusNotFound
		}
		http.Error(w, Humanize(err, 0).Error(), code)
		return
	}
	defer resp.Body.Close()
	for _, k := range []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"} {
		if v := resp.Header.Get(k); v != "" {
			w.Header().Set(k, v)
		}
	}
	w.WriteHeader(resp.StatusCode)
	_, _ = io.CopyBuffer(w, resp.Body, make([]byte, 1<<20))
}

/* ---------- Pictures ---------- */

// serveFeiniuImage is one of the server's pictures: ".../feiniu?p=<path>&w=",
// or ".../<item>?type=Primary|Backdrop|Thumb|Logo", looked up.
func (g *Gateway) serveFeiniuImage(w http.ResponseWriter, r *http.Request, srv store.MountServer, id string) {
	q := r.URL.Query()
	p, width := fnText(q.Get("p")), 480
	if id != "feiniu" {
		it, err := fnItemKept(srv, id)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		pick := func(ps ...fnText) {
			for _, x := range ps {
				if p == "" {
					p = x
				}
			}
		}
		of := fnShowOf(srv, it)
		switch q.Get("type") {
		case "Backdrop":
			width = 1920
			pick(it.Backdrops, of.show.Backdrops)
		case "Thumb":
			width = 720
			if it.Type == "Episode" {
				pick(it.still())
			}
			pick(it.Backdrops, of.show.Backdrops)
		case "Logo":
			width = 800
			pick(it.Logos, of.show.Logos)
		default:
			if it.Type == "Episode" {
				pick(of.show.poster())
			}
			pick(it.poster())
		}
	}
	if n, err := strconv.Atoi(q.Get("w")); err == nil && n >= 64 && n <= 3840 {
		width = n
	}
	path, query, ok := fnImagePath(string(p))
	if !ok {
		http.NotFound(w, r)
		return
	}
	if len(query) == 0 {
		query = map[string]string{"w": strconv.Itoa(width)}
	}
	var resp *http.Response
	ask := func() error {
		return fnWith(r.Context(), srv, func(tok string) (err error) {
			if resp, err = fnSend(r.Context(), srv, fnRequest{method: http.MethodGet, path: path, query: query, raw: true}, tok); err != nil {
				return err
			}
			if err = fnNoFile(resp); err != nil {
				resp.Body.Close()
			}
			return err
		})
	}
	err := ask()
	if err != nil && !errors.Is(err, errFnToken) && r.Context().Err() == nil {
		// Pictures are made when they are first asked for, and that request
		// gets none.
		select {
		case <-time.After(1200 * time.Millisecond):
			err = ask()
		case <-r.Context().Done():
			return
		}
	}
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer resp.Body.Close()
	if ct := resp.Header.Get("Content-Type"); ct != "" {
		w.Header().Set("Content-Type", ct)
	}
	w.Header().Set("Cache-Control", "public, max-age=86400")
	_, _ = io.Copy(w, resp.Body)
}

// fnImagePath is a picture's path in the API, with parameters it may bring
// along. It leads nowhere else.
func fnImagePath(p string) (path string, query map[string]string, ok bool) {
	p, raw, _ := strings.Cut(p, "?")
	if p = strings.Trim(p, "/"); p == "" || isHTTP(p) {
		return "", nil, false
	}
	segs := strings.Split(p, "/")
	for i, s := range segs {
		if s == "" || s == "." || s == ".." || strings.Contains(s, "\\") {
			return "", nil, false
		}
		segs[i] = url.PathEscape(s)
	}
	if vals, err := url.ParseQuery(raw); err == nil && len(vals) > 0 {
		query = map[string]string{}
		for k := range vals {
			query[k] = vals.Get(k)
		}
	}
	return fnAPI + "/sys/img/" + strings.Join(segs, "/"), query, true
}

/* ---------- Subtitles ---------- */

func fnSubs(srv store.MountServer, itemID, media string) ([]ServerSub, error) {
	st, err := fnStreamsOf(context.Background(), srv, itemID)
	if err != nil {
		return nil, err
	}
	if media == "" && len(st.Files) > 0 {
		media = st.Files[0].GUID
	}
	video := ""
	for _, f := range st.Files {
		if f.GUID == media {
			video = f.name()
		}
	}
	var out []ServerSub
	for _, s := range st.Subtitles {
		ext := firstNonEmptyStr(serverSubExt(s.Format), serverSubExt(s.Codec))
		if s.External == 0 || s.Media != media || s.GUID == "" || ext == "" {
			continue
		}
		sub := ServerSub{Index: len(out), Key: s.GUID, Ext: ext, Lang: s.Language, Default: s.Default > 0, Forced: s.Forced > 0, item: itemID, source: media}
		sub.named("", video, s.Title)
		out = append(out, sub)
	}
	return out, nil
}

func fnReadSub(ctx context.Context, srv store.MountServer, guid string) ([]byte, error) {
	var b []byte
	err := fnWith(ctx, srv, func(tok string) error {
		// Signed like the rest of the API, though a file comes back.
		path := fnAPI + "/subtitle/dl/" + url.PathEscape(guid)
		resp, err := fnSend(ctx, srv, fnRequest{method: http.MethodGet, path: path, stream: true}, tok)
		if err != nil {
			return err
		}
		defer resp.Body.Close()
		if err := fnNoFile(resp); err != nil {
			return err
		}
		if b, err = io.ReadAll(io.LimitReader(resp.Body, ServerSubMax+1)); err != nil {
			return err
		}
		if len(b) == 0 || len(b) > ServerSubMax {
			return fmt.Errorf("subtitle of %d bytes", len(b))
		}
		return nil
	})
	return b, err
}

/* ---------- Progress ---------- */

// fnReport tells the server where playback is; at the end, that the item was
// watched. It knows no pauses. The first seconds aren't told: a film that is
// only opening would lose the place it was left at.
func fnReport(srv store.MountServer, itemID string, positionSec float64, state PlayState) error {
	if state == PlayStarted || positionSec < 5 {
		return nil
	}
	media := ""
	if v, ok := mbPlays.Load(mbPlayKey(srv, itemID)); ok {
		media = v.(mbPlay).source
	}
	info, err := fnPlayInfoOf(srv, itemID, media)
	if err != nil {
		return err
	}
	media = firstNonEmptyStr(media, info.MediaGUID)
	dur := info.Item.seconds()
	err = fnPost(srv, "/play/record", map[string]any{
		"item_guid": itemID, "media_guid": media, "video_guid": info.VideoGUID, "audio_guid": info.AudioGUID, "subtitle_guid": info.SubtitleGUID,
		"play_link": fnRangePath + media, "ts": int(positionSec), "duration": dur,
	}, nil)
	if err == nil && state == PlayStopped && dur > 0 && positionSec >= float64(dur)*0.9 {
		return fnSetPlayed(srv, itemID, true)
	}
	return err
}

// fnEpisodeSkip is what the user set to skip of a show, in the server's own
// player.
func fnEpisodeSkip(srv store.MountServer, itemID string) (ServerEpisode, error) {
	it, err := fnItemKept(srv, itemID)
	if err != nil {
		return ServerEpisode{}, err
	}
	of := fnShowOf(srv, it)
	out := ServerEpisode{
		Type: fnTypes[it.Type], SeriesID: of.show.GUID, SeriesName: firstNonEmptyStr(it.TVTitle, of.show.Title), Season: int(it.Season), Episode: int(it.Episode),
		Duration: float64(it.seconds()), Chapters: []ServerChapter{}, Segments: []ServerSegment{},
	}
	if it.Type != "Episode" {
		return out, nil
	}
	out.SeasonID = it.ParentGUID
	info, err := fnPlayInfoOf(srv, itemID, "")
	if err != nil {
		return out, nil
	}
	if out.Duration == 0 {
		out.Duration = float64(info.Item.seconds())
	}
	if n := float64(info.Config.Opening); n > 0 && (out.Duration == 0 || n < out.Duration) {
		out.Segments = append(out.Segments, ServerSegment{Type: "intro", Start: 0, End: n})
	}
	if n := float64(info.Config.Ending); n > 0 && n < out.Duration {
		out.Segments = append(out.Segments, ServerSegment{Type: "outro", Start: out.Duration - n, End: out.Duration})
	}
	if len(out.Segments) > 0 {
		out.Source = "feiniu"
	}
	return out, nil
}

func fnSeasonEpisodes(srv store.MountServer, showID, seasonID string) ([]SeasonEpisode, error) {
	var list []fnItem
	var err error
	if seasonID != "" {
		list, err = fnEpisodeList(srv, seasonID)
	} else {
		list, err = fnAllEpisodes(srv, showID)
	}
	var out []SeasonEpisode
	for _, it := range list {
		out = append(out, SeasonEpisode{ID: it.GUID, Season: int(it.Season), Episode: int(it.Episode), URL: fnStreamAddr(srv, it.GUID, ""), Dur: float64(it.seconds())})
	}
	return out, err
}
