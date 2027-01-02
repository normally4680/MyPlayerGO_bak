package mpv

import (
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/nscale"
)

func TestNScaleSignal(t *testing.T) {
	video := func(matrix, gamma string) nscalePicture {
		return nscalePicture{Matrix: matrix, Gamma: gamma, Levels: "limited"}
	}
	full := video("bt.709", "bt.1886")
	full.Levels = "full"
	for _, c := range []struct {
		what   string
		p      nscalePicture
		dovi   int
		pqBase bool
		want   string
	}{
		{"SDR", video("bt.709", "bt.1886"), 0, false, nscale.SDR},
		{"DVD", video("bt.601", "bt.1886"), 0, false, nscale.SDR},
		{"SDR in BT.2020", video("bt.2020-ncl", "bt.1886"), 0, false, nscale.SDR},
		{"HDR10, HDR10+", video("bt.2020-ncl", "pq"), 0, false, nscale.HDR},
		{"HLG", video("bt.2020-ncl", "hlg"), 0, false, ""},
		{"a camera's log", video("bt.2020-ncl", "s-log2"), 0, false, ""},
		{"full range", full, 0, false, ""},
		{"RGB", nscalePicture{Matrix: "rgb", Gamma: "pq", Levels: "full"}, 0, false, ""},
		{"Dolby Vision 5", video("dolbyvision", "pq"), 5, false, ""},
		{"Dolby Vision 7", video("dolbyvision", "pq"), 7, true, nscale.HDR},
		{"Dolby Vision 8.1", video("dolbyvision", "pq"), 8, true, nscale.HDR},
		{"Dolby Vision 8.4, or 8 not known", video("dolbyvision", "pq"), 8, false, ""},
		{"Dolby Vision 10", video("dolbyvision", "pq"), 10, false, ""},
		{"Dolby Vision mapped by the extension", nscalePicture{Matrix: "rgb", Gamma: "pq", Levels: "full"}, 8, true, ""},
	} {
		if got := nscaleSignal(c.p, c.dovi, c.pqBase); got != c.want {
			t.Errorf("%s: %q, want %q", c.what, got, c.want)
		}
	}
}

func TestNScaleSizes(t *testing.T) {
	for _, c := range []struct {
		what     string
		p        nscalePicture
		osd      osdDims
		shown    nscale.Size
		enlarged float64
	}{
		{"bars", nscalePicture{W: 1920, H: 800}, osdDims{W: 3840, H: 2160, MT: 280, MB: 280}, nscale.Size{W: 3840, H: 1600}, 2},
		{"zoomed in", nscalePicture{W: 1920, H: 800}, osdDims{W: 3840, H: 2160, ML: -672, MR: -672}, nscale.Size{W: 3840, H: 2160}, 2.7},
		{"turned", nscalePicture{W: 1280, H: 720, Rotate: 90}, osdDims{W: 1600, H: 1400, ML: 406, MR: 407}, nscale.Size{W: 1400, H: 787}, 1.0937},
		{"cropped", nscalePicture{W: 1920, H: 1080, CropW: 1920, CropH: 800}, osdDims{W: 1920, H: 1080, MT: 140, MB: 140}, nscale.Size{W: 1920, H: 800}, 1},
		{"no window yet", nscalePicture{W: 1920, H: 1080}, osdDims{}, nscale.Size{}, 0},
	} {
		shown, enlarged := nscaleSizes(c.p, c.osd)
		if shown != c.shown || enlarged < c.enlarged-0.001 || enlarged > c.enlarged+0.001 {
			t.Errorf("%s: %v ×%.4f, want %v ×%.4f", c.what, shown, enlarged, c.shown, c.enlarged)
		}
	}
}

func TestNScaleExcludesTheOthers(t *testing.T) {
	e := Enhance{NScale: "full", Anime4K: "a", Anime4KHQ: true, NvidiaVSR: true, IntelVSR: true, NvidiaHDR: true}.Normalized()
	if e.NScale != "full" || e.Anime4K != "" || e.Anime4KHQ || e.NvidiaVSR || e.IntelVSR || !e.NvidiaHDR {
		t.Errorf("%+v", e)
	}
	if e := (Enhance{NScale: "huge", Anime4K: "a"}).Normalized(); e.NScale != "" || e.Anime4K != "a" {
		t.Errorf("%+v", e)
	}
}

func TestNScaleWatch(t *testing.T) {
	const fps = 60.0
	run := func(seconds int, look func(sec float64) nscaleLook) (string, int) {
		var w nscaleWatch
		start := time.Now()
		for i := range seconds * 2 {
			sec := float64(i) / 2
			if why := w.see(start.Add(time.Duration(i)*500*time.Millisecond), true, func() nscaleLook { return look(sec) }); why != "" {
				return why, int(sec)
			}
		}
		return "", seconds
	}
	at := func(drops, cost float64) func(float64) nscaleLook {
		return func(sec float64) nscaleLook { return nscaleLook{drops: drops * sec, fps: fps, cost: cost, runs: true} }
	}
	for _, c := range []struct {
		what string
		look func(float64) nscaleLook
		want string
	}{
		{"fine", at(0, 0.004), ""},
		{"one in a hundred", at(0.6, 0.0147), ""},
		{"the card is full", at(2.4, 0.0162), "slow"}, // the full model, HDR10 1080p60 on a Radeon 880M
		{"counted anew in a loop", func(sec float64) nscaleLook {
			return nscaleLook{drops: 10 * float64(int(sec)%5+1), fps: fps, cost: 0.0162, runs: true}
		}, "slow"},
		{"drops for another reason", at(20, 0.004), ""},
		{"drops, cost not known", at(20, 0), "slow"},
		{"left out with an error", func(float64) nscaleLook { return nscaleLook{fps: fps, errors: 1} }, "failed"},
		{"left out in silence", func(float64) nscaleLook { return nscaleLook{fps: fps} }, "failed"},
		{"an error of another shader", func(float64) nscaleLook { return nscaleLook{fps: fps, runs: true, errors: 1} }, ""},
	} {
		why, after := run(60, c.look)
		if why != c.want || why != "" && after > 12 {
			t.Errorf("%s: %q after %d s, want %q", c.what, why, after, c.want)
		}
	}
	// A seek now and then: never judged by the frames it costs.
	var w nscaleWatch
	start := time.Now()
	for i := range 200 {
		steady := i%16 != 0
		if why := w.see(start.Add(time.Duration(i)*500*time.Millisecond), steady, func() nscaleLook { return at(30, 0.016)(float64(i / 16)) }); why != "" {
			t.Fatalf("seeking: %q", why)
		}
	}
}

func TestNScaleOffForHeavierFilmsOnly(t *testing.T) {
	o := nscaleOff{load: 1920 * 1080 * 60}
	if o.why(1920*1080*60) != "slow" || o.why(1920*1080*24) != "" || (nscaleOff{failed: true}).why(1) != "failed" || (nscaleOff{}).why(1e12) != "" {
		t.Error("wrong film")
	}
}

func TestNScaleCacheKeepsTheNewest(t *testing.T) {
	dir := t.TempDir()
	for i, n := range []string{"a", "b", "c", "d"} {
		f := filepath.Join(dir, n)
		if err := os.WriteFile(f, []byte(n), 0o644); err != nil {
			t.Fatal(err)
		}
		at := time.Now().Add(time.Duration(i) * time.Minute)
		_ = os.Chtimes(f, at, at)
	}
	pruneFiles(dir, 2)
	var left []string
	es, _ := os.ReadDir(dir)
	for _, e := range es {
		left = append(left, e.Name())
	}
	if !slices.Equal(left, []string{"c", "d"}) {
		t.Errorf("%v", left)
	}
}

func TestNScaleOffAsksNothing(t *testing.T) {
	// No connection: a question would panic.
	c := &Controller{portableRoot: t.TempDir()}
	r := c.enhRun()
	defer enhRuns.Delete(c)
	c.syncNScale(r, nil, true)
	if len(c.EnhanceShaders()) != 0 || r.nscale.mode != "" {
		t.Error("something is on")
	}
}

// A shader for every size is never beside another: both would run.
func TestNScaleList(t *testing.T) {
	plan := func(w, h int) nscale.Plan {
		p, ok := nscale.PlanFor(nscale.Full, nscale.SDR, nscale.Size{W: 1280, H: 720}, nscale.Size{W: w, H: h})
		if !ok {
			t.Fatal("no plan")
		}
		return p
	}
	var n nscaleRun
	put := func(w, h int) { p := plan(w, h); n.put(p, p.Name()) }
	want := func(what string, l ...string) {
		t.Helper()
		if !slices.Equal(n.paths(), l) {
			t.Errorf("%s: %v, want %v", what, n.paths(), l)
		}
	}
	const all = "nscale-1.0-sdr-1280x720.glsl"
	at := func(s string) string { return "nscale-1.0-sdr-1280x720-" + s + ".glsl" }
	put(1920, 1080)
	want("twice the film or less", all)
	if !n.has(plan(2560, 1440)) || n.has(plan(3840, 2160)) {
		t.Error("has")
	}
	put(3840, 2160)
	put(3000, 1688)
	want("larger", at("3840x2160"), at("3000x1688"))
	put(3100, 1744)
	put(3200, 1800)
	want("the last three", at("3000x1688"), at("3100x1744"), at("3200x1800"))
	put(1920, 1080)
	want("smaller again", all)
	n.dropShared()
	want("not enlarged")
}
