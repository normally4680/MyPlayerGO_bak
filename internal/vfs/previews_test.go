package vfs

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"image"
	"image/color"
	"image/draw"
	"image/jpeg"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func shade(n int) color.Gray { return color.Gray{Y: uint8(20 + n*20)} }

func grayJPEG(w, h int, at func(x, y int) color.Gray) []byte {
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := range h {
		for x := range w {
			img.Set(x, y, at(x, y))
		}
	}
	var b bytes.Buffer
	_ = jpeg.Encode(&b, img, &jpeg.Options{Quality: 95})
	return b.Bytes()
}

// shadeOf is the number of the picture b, and its size.
func shadeOf(t *testing.T, b []byte) (n, w, h int) {
	t.Helper()
	img, err := jpeg.Decode(bytes.NewReader(b))
	if err != nil {
		t.Fatal(err)
	}
	r := img.Bounds()
	one := image.NewGray(image.Rect(0, 0, 1, 1))
	draw.Draw(one, one.Bounds(), img, image.Pt(r.Min.X+r.Dx()/2, r.Min.Y+r.Dy()/2), draw.Src)
	return (int(one.Pix[0]) - 20 + 10) / 20, r.Dx(), r.Dy()
}

func bifOf(unit uint32, step uint32, n int) []byte {
	b := append([]byte{}, bifMagic...)
	u := func(v uint32) { b = binary.LittleEndian.AppendUint32(b, v) }
	u(0)
	u(uint32(n))
	u(unit)
	b = append(b, make([]byte, 44)...)
	var pics [][]byte
	off := uint32(64 + 8*(n+1))
	for i := range n {
		p := grayJPEG(32, 18, func(_, _ int) color.Gray { return shade(i) })
		u(uint32(i) * step)
		u(off)
		off += uint32(len(p))
		pics = append(pics, p)
	}
	u(0xFFFFFFFF)
	u(off)
	return append(b, bytes.Join(pics, nil)...)
}

func TestTrickplay(t *testing.T) {
	const w, h = 320, 180
	var mu sync.Mutex
	asked := map[string]int{}
	s := httptest.NewServer(http.HandlerFunc(func(rw http.ResponseWriter, r *http.Request) {
		mu.Lock()
		asked[r.URL.Path]++
		mu.Unlock()
		info := func(w int) map[string]any {
			return map[string]any{"Width": w, "Height": w * 9 / 16, "TileWidth": 2, "TileHeight": 2, "ThumbnailCount": 7, "Interval": 10000}
		}
		switch p := r.URL.Path; {
		case strings.HasSuffix(p, "/AuthenticateByName"):
			_ = json.NewEncoder(rw).Encode(map[string]any{"AccessToken": "tok", "User": map[string]any{"Id": "u1"}})
		case r.Header.Get("X-Emby-Token") != "tok":
			http.Error(rw, "no", 401)
		case p == "/Users/u1/Items/f1":
			_ = json.NewEncoder(rw).Encode(map[string]any{"Trickplay": map[string]any{
				"AB-01": map[string]any{"640": info(640), "320": info(w)}, "other": map[string]any{"320": info(w)}}})
		case p == "/Users/u1/Items/bare":
			_ = json.NewEncoder(rw).Encode(map[string]any{"Name": "x"})
		case strings.HasPrefix(p, "/Videos/f1/Trickplay/320/") && r.URL.Query().Get("mediaSourceId") == "AB-01":
			first, rows := 0, 2
			if strings.HasSuffix(p, "/1.jpg") {
				first = 4
			}
			_, _ = rw.Write(grayJPEG(2*w, rows*h, func(x, y int) color.Gray { return shade(first + x/w + 2*(y/h)) }))
		default:
			http.NotFound(rw, r)
		}
	}))
	defer s.Close()
	srv := store.MountServer{ID: "tp1", Protocol: "Jellyfin", Address: s.URL, Username: "u", Password: "p"}
	ctx := context.Background()
	set, err := OpenServerPreviews(ctx, srv, "f1", s.URL+"/Videos/f1/stream?static=true&MediaSourceId=ab01")
	if err != nil || set == nil {
		t.Fatalf("%v %v", set, err)
	}
	if set.Near(15) != nil {
		t.Error("near before anything was fetched")
	}
	for _, c := range []struct {
		sec  float64
		want int
	}{{0, 0}, {-3, 0}, {9.9, 0}, {10, 1}, {25, 2}, {39, 3}, {41, 4}, {69, 6}, {900, 6}} {
		b, err := set.At(ctx, c.sec)
		if err != nil {
			t.Fatal(err)
		}
		if n, gw, gh := shadeOf(t, b); n != c.want || gw != w || gh != h {
			t.Errorf("at %v: picture %d (%dx%d), want %d", c.sec, n, gw, gh, c.want)
		}
		if set.Near(c.sec) == nil {
			t.Errorf("near %v: nothing", c.sec)
		}
	}
	set.Warm(ctx, 50)
	mu.Lock()
	if asked["/Videos/f1/Trickplay/320/0.jpg"] != 1 || asked["/Videos/f1/Trickplay/320/1.jpg"] != 1 || asked["/Videos/f1/Trickplay/320/2.jpg"] != 0 {
		t.Errorf("asked %v", asked)
	}
	mu.Unlock()
	if set, err := OpenServerPreviews(ctx, srv, "bare", s.URL+"/Videos/bare/stream?MediaSourceId=bare"); set != nil || err != nil {
		t.Errorf("a film without: %v %v", set, err)
	}
	if set, _ := OpenServerPreviews(ctx, srv, "f1", s.URL+"/Videos/f1/stream?MediaSourceId=third"); set != nil {
		t.Error("another version's pictures")
	}
}

func TestBifPreviews(t *testing.T) {
	s := httptest.NewServer(http.HandlerFunc(func(rw http.ResponseWriter, r *http.Request) {
		switch p := r.URL.Path; {
		case strings.HasSuffix(p, "/AuthenticateByName"):
			_ = json.NewEncoder(rw).Encode(map[string]any{"AccessToken": "tok", "User": map[string]any{"Id": "u1"}})
		case r.Header.Get("X-Emby-Token") != "tok" && r.Header.Get("X-Plex-Token") != "ptok":
			http.Error(rw, "no", 401)
		case p == "/Videos/f1/index.bif" && r.URL.Query().Get("Width") == "320" && r.URL.Query().Get("MediaSourceId") == "v1", p == "/library/parts/7/indexes/sd":
			_, _ = rw.Write(bifOf(0, 10, 8))
		case p == "/library/metadata/m1":
			_ = json.NewEncoder(rw).Encode(map[string]any{"MediaContainer": map[string]any{"Metadata": []any{map[string]any{"ratingKey": "m1", "Media": []any{
				map[string]any{"id": 1, "Part": []any{map[string]any{"id": 6, "key": "/library/parts/6/1/a.mkv"}}},
				map[string]any{"id": 2, "Part": []any{map[string]any{"id": 7, "key": "/library/parts/7/1/b.mkv", "indexes": "sd"}}},
			}}}}})
		default:
			http.NotFound(rw, r)
		}
	}))
	defer s.Close()
	ctx := context.Background()
	emby := store.MountServer{ID: "bf1", Protocol: "Emby", Address: s.URL, Username: "u", Password: "p"}
	plex := store.MountServer{ID: "bf2", Protocol: "Plex", Address: s.URL, Password: "ptok"}
	for name, open := range map[string]func() (ServerPreviews, error){
		"Emby": func() (ServerPreviews, error) {
			return OpenServerPreviews(ctx, emby, "f1", s.URL+"/Videos/f1/stream?MediaSourceId=v1")
		},
		"Plex": func() (ServerPreviews, error) {
			return OpenServerPreviews(ctx, plex, "m1", s.URL+"/library/parts/7/1/b.mkv?X-Plex-Token=ptok")
		},
	} {
		set, err := open()
		if err != nil || set == nil {
			t.Fatalf("%s: %v %v", name, set, err)
		}
		for _, c := range []struct {
			sec  float64
			want int
		}{{0, 0}, {9, 0}, {10, 1}, {34, 3}, {500, 7}} {
			if n, _, _ := shadeOf(t, set.Near(c.sec)); n != c.want {
				t.Errorf("%s at %v: picture %d, want %d", name, c.sec, n, c.want)
			}
		}
	}
	if set, err := OpenServerPreviews(ctx, emby, "f2", s.URL+"/Videos/f2/stream"); set != nil || err == nil {
		t.Errorf("Emby without: %v %v", set, err)
	}
	if set, err := OpenServerPreviews(ctx, plex, "m1", s.URL+"/library/parts/6/1/a.mkv?X-Plex-Token=ptok"); set != nil || err != nil {
		t.Errorf("Plex without: %v %v", set, err)
	}
}

func TestParseBif(t *testing.T) {
	good := bifOf(1000, 10, 4)
	if parseBif(good) == nil {
		t.Fatal("a good file")
	}
	if f := parseBif(bifOf(500, 10, 4)); f == nil || f.times[2] != 10 {
		t.Errorf("times in half seconds: %+v", f)
	}
	if parseBif(bifOf(1000, 300, 4)) != nil {
		t.Error("chapter pictures taken for previews")
	}
	for i := range len(good) {
		if i < 64+8*5 && parseBif(good[:i]) != nil {
			t.Fatalf("cut at %d", i)
		}
	}
	if parseBif(good[:len(good)-1]) != nil {
		t.Error("a file cut short")
	}
	bad := bytes.Clone(good)
	binary.LittleEndian.PutUint32(bad[12:], 0xFFFFFFFF)
	if parseBif(bad) != nil || parseBif([]byte("<html>")) != nil {
		t.Error("not a BIF")
	}
}
