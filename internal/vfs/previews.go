package vfs

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	"io"
	"math"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// The scrub pictures a media server has made ahead of time: Jellyfin's
// Trickplay (sheets of small pictures), Emby's and Plex's BIF files (all of a
// film's pictures in one). They cost a few MB a film, where making them here
// reads the film itself at every spot, over the network.

// ServerPreviews are the ready-made pictures of one version of a film.
type ServerPreviews interface {
	// At is the picture shown at sec, fetched when it isn't here yet.
	At(ctx context.Context, sec float64) ([]byte, error)
	// Near is the same, or nil when it would have to be fetched.
	Near(sec float64) []byte
	// Warm fetches them all, beginning with those around sec.
	Warm(ctx context.Context, sec float64)
}

const (
	previewWidth   = 320
	previewFileMax = 64 << 20
	// A server without real previews may answer with a film's few chapter
	// pictures: too far apart to scrub by.
	previewGapMax = 60.0
	previewRetry  = 10 * time.Second
)

var errNoPreview = errors.New("no preview picture")

// OpenServerPreviews asks srv for the pictures of the film that stream plays
// (itemID when the address doesn't say). nil without an error: it has none.
func OpenServerPreviews(ctx context.Context, srv store.MountServer, itemID, stream string) (ServerPreviews, error) {
	switch srv.Protocol {
	case "Jellyfin", "Emby":
		item, source := mbStreamIDs(stream)
		if item == "" {
			item = itemID
		}
		if item == "" {
			return nil, nil
		}
		if srv.Protocol == "Jellyfin" {
			return openTrickplay(ctx, srv, item, source)
		}
		q := url.Values{"Width": {fmt.Sprint(previewWidth)}}
		if source != "" {
			q.Set("MediaSourceId", source)
		}
		return openBif(ctx, func(ctx context.Context) ([]byte, error) {
			return mbPreviewFile(ctx, srv, fmt.Sprintf("/Videos/%s/index.bif?%s", url.PathEscape(item), q.Encode()))
		})
	case "Plex":
		return openPlexPreviews(ctx, srv, itemID, stream)
	}
	return nil, nil
}

func mbPreviewFile(ctx context.Context, srv store.MountServer, p string) (b []byte, err error) {
	err = mbCall(srv, func(s mbSession) (err error) {
		b, err = previewFile(ctx, srv, mbBase(srv)+p, func(req *http.Request) {
			req.Header.Set("X-Emby-Token", s.token)
			req.Header.Set("X-Emby-Authorization", mbAuthHeader+`, Token="`+s.token+`"`)
			req.Header.Set("Authorization", mbAuthHeader+`, Token="`+s.token+`"`)
		})
		return err
	})
	return b, err
}

func previewFile(ctx context.Context, srv store.MountServer, addr string, sign func(*http.Request)) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, addr, nil)
	if err != nil {
		return nil, userErr(i18n.T("vfs.err.badAddress"), err)
	}
	sign(req)
	req.Header.Set("Accept", "*/*")
	resp, err := streamClientFor(srv).Do(req)
	if err != nil {
		return nil, Humanize(err, EndpointOf(srv).Port)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, httpStatusErr(resp.StatusCode, srv.Protocol)
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, previewFileMax+1))
	if err == nil && len(b) > previewFileMax {
		err = errNoPreview
	}
	return b, err
}

/* ---------- Jellyfin ---------- */

type trickplayInfo struct {
	Width          int `json:"Width"`
	Height         int `json:"Height"`
	TileWidth      int `json:"TileWidth"`
	TileHeight     int `json:"TileHeight"`
	ThumbnailCount int `json:"ThumbnailCount"`
	Interval       int `json:"Interval"` // ms
}

func (i trickplayInfo) valid() bool {
	return i.Width > 0 && i.Height > 0 && i.TileWidth > 0 && i.TileHeight > 0 && i.ThumbnailCount > 0 && i.Interval > 0 &&
		i.Width*i.TileWidth <= 1<<15 && i.Height*i.TileHeight <= 1<<15 && float64(i.Interval)/1000 <= previewGapMax
}

type sheetFile struct {
	done   chan struct{}
	b      []byte
	err    error
	failed time.Time
}

type trickplay struct {
	info trickplayInfo
	get  func(ctx context.Context, sheet int) ([]byte, error)

	mu     sync.Mutex
	sheets map[int]*sheetFile
	// The last sheet decoded: scrubbing stays on one for minutes of film.
	openN int
	open  image.Image
}

func openTrickplay(ctx context.Context, srv store.MountServer, item, source string) (ServerPreviews, error) {
	var it struct {
		Trickplay map[string]map[string]trickplayInfo `json:"Trickplay"`
	}
	err := mbCall(srv, func(s mbSession) error {
		return mbGetJSONCtx(ctx, srv, s, fmt.Sprintf("%s/Users/%s/Items/%s?Fields=Trickplay", mbBase(srv), s.userID, url.PathEscape(item)), &it)
	})
	if err != nil {
		return nil, err
	}
	plain := func(id string) string { return strings.ToLower(strings.ReplaceAll(id, "-", "")) }
	want := source
	if want == "" {
		want = item // the first version has the item's own ID
	}
	var sizes map[string]trickplayInfo
	for id, m := range it.Trickplay {
		if plain(id) == plain(want) || source == "" && len(it.Trickplay) == 1 {
			sizes, source = m, id
			break
		}
	}
	var best trickplayInfo
	off := func(i trickplayInfo) float64 { return math.Abs(float64(i.Width - previewWidth)) }
	for _, i := range sizes {
		if i.valid() && (best.Width == 0 || off(i) < off(best)) {
			best = i
		}
	}
	if best.Width == 0 {
		return nil, nil
	}
	return &trickplay{info: best, sheets: map[int]*sheetFile{}, openN: -1, get: func(ctx context.Context, n int) ([]byte, error) {
		return mbPreviewFile(ctx, srv, fmt.Sprintf("/Videos/%s/Trickplay/%d/%d.jpg?mediaSourceId=%s", url.PathEscape(item), best.Width, n, url.QueryEscape(source)))
	}}, nil
}

// place is the sheet that has the picture at sec, and its number on it.
func (t *trickplay) place(sec float64) (sheet, n int) {
	n = int(max(sec, 0) * 1000 / float64(t.info.Interval))
	n = min(n, t.info.ThumbnailCount-1)
	per := t.info.TileWidth * t.info.TileHeight
	return n / per, n % per
}

func (t *trickplay) sheet(ctx context.Context, n int) ([]byte, error) {
	t.mu.Lock()
	f := t.sheets[n]
	if f == nil || !f.failed.IsZero() && time.Since(f.failed) > previewRetry {
		f = &sheetFile{done: make(chan struct{})}
		t.sheets[n] = f
		go func() {
			// Not the caller's context: the next one wants it too.
			ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), time.Minute)
			defer cancel()
			b, err := t.get(ctx, n)
			t.mu.Lock()
			if f.b, f.err = b, err; err != nil {
				f.failed = time.Now()
			}
			t.mu.Unlock()
			close(f.done)
		}()
	}
	t.mu.Unlock()
	select {
	case <-f.done:
		return f.b, f.err
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (t *trickplay) cut(sheet, n int, b []byte) ([]byte, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.openN != sheet {
		cfg, err := jpeg.DecodeConfig(bytes.NewReader(b))
		if err != nil || cfg.Width > 1<<15 || cfg.Height > 1<<15 || cfg.Width*cfg.Height > 1<<27 {
			return nil, errNoPreview
		}
		img, err := jpeg.Decode(bytes.NewReader(b))
		if err != nil {
			return nil, err
		}
		t.openN, t.open = sheet, img
	}
	at := image.Pt(n%t.info.TileWidth*t.info.Width, n/t.info.TileWidth*t.info.Height)
	r := image.Rectangle{Min: at, Max: at.Add(image.Pt(t.info.Width, t.info.Height))}.Add(t.open.Bounds().Min).Intersect(t.open.Bounds())
	sub, ok := t.open.(interface {
		SubImage(image.Rectangle) image.Image
	})
	if !ok || r.Empty() {
		return nil, errNoPreview
	}
	var out bytes.Buffer
	if err := jpeg.Encode(&out, sub.SubImage(r), &jpeg.Options{Quality: 85}); err != nil {
		return nil, err
	}
	return out.Bytes(), nil
}

func (t *trickplay) At(ctx context.Context, sec float64) ([]byte, error) {
	sheet, n := t.place(sec)
	b, err := t.sheet(ctx, sheet)
	if err != nil {
		return nil, err
	}
	return t.cut(sheet, n, b)
}

func (t *trickplay) Near(sec float64) []byte {
	sheet, n := t.place(sec)
	t.mu.Lock()
	var b []byte
	if f := t.sheets[sheet]; f != nil {
		b = f.b
	}
	t.mu.Unlock()
	if b == nil {
		return nil
	}
	out, _ := t.cut(sheet, n, b)
	return out
}

func (t *trickplay) Warm(ctx context.Context, sec float64) {
	first, _ := t.place(sec)
	last, _ := t.place(math.MaxInt32)
	for i := 0; i <= last; i++ {
		if _, err := t.sheet(ctx, (first+i)%(last+1)); err != nil {
			return
		}
	}
}

/* ---------- Emby and Plex ---------- */

func openPlexPreviews(ctx context.Context, srv store.MountServer, itemID, stream string) (ServerPreviews, error) {
	if itemID == "" {
		return nil, nil
	}
	m, err := plexMeta(srv, itemID, "")
	if err != nil {
		return nil, err
	}
	for _, md := range m.Media {
		for _, p := range md.Part {
			if p.Key == "" || !strings.Contains(stream, p.Key+"?") {
				continue
			}
			if !strings.Contains(p.Indexes, "sd") || p.ID == "" {
				return nil, nil
			}
			return openBif(ctx, func(ctx context.Context) ([]byte, error) {
				return previewFile(ctx, srv, fmt.Sprintf("%s/library/parts/%s/indexes/sd", plexBase(srv), url.PathEscape(string(p.ID))), func(req *http.Request) { plexHeaders(req, srv.Password) })
			})
		}
	}
	return nil, nil
}

// bif is a film's pictures in Roku's format: a header, a table of times and
// offsets, then the JPEGs one after another.
type bif struct {
	b     []byte
	times []float64 // seconds
	offs  []uint32  // one more than times: where the last picture ends
}

var bifMagic = []byte{0x89, 'B', 'I', 'F', 0x0D, 0x0A, 0x1A, 0x0A}

func openBif(ctx context.Context, get func(context.Context) ([]byte, error)) (ServerPreviews, error) {
	b, err := get(ctx)
	if err != nil {
		return nil, err
	}
	if f := parseBif(b); f != nil {
		return f, nil
	}
	return nil, nil
}

// parseBif returns nil for anything but a usable file.
func parseBif(b []byte) *bif {
	const head = 64
	if len(b) < head+8 || !bytes.Equal(b[:8], bifMagic) {
		return nil
	}
	count := int(binary.LittleEndian.Uint32(b[12:]))
	unit := float64(binary.LittleEndian.Uint32(b[16:])) / 1000
	if unit == 0 {
		unit = 1
	}
	if count < 2 || count > (len(b)-head)/8-1 {
		return nil
	}
	f := &bif{b: b, times: make([]float64, count), offs: make([]uint32, count+1)}
	for i := range f.offs {
		e := b[head+8*i:]
		f.offs[i] = binary.LittleEndian.Uint32(e[4:])
		if int64(f.offs[i]) > int64(len(b)) || i > 0 && f.offs[i] < f.offs[i-1] {
			return nil
		}
		if i < count {
			f.times[i] = float64(binary.LittleEndian.Uint32(e)) * unit
			if i > 0 && f.times[i] <= f.times[i-1] {
				return nil
			}
		}
	}
	if (f.times[count-1]-f.times[0])/float64(count-1) > previewGapMax {
		return nil
	}
	return f
}

func (f *bif) Near(sec float64) []byte {
	// The last picture not after sec.
	i := max(sort.Search(len(f.times), func(i int) bool { return f.times[i] > sec })-1, 0)
	p := f.b[f.offs[i]:f.offs[i+1]]
	if len(p) < 4 || p[0] != 0xFF || p[1] != 0xD8 {
		return nil
	}
	return p
}

func (f *bif) At(_ context.Context, sec float64) ([]byte, error) {
	if p := f.Near(sec); p != nil {
		return p, nil
	}
	return nil, errNoPreview
}

func (f *bif) Warm(context.Context, float64) {}
