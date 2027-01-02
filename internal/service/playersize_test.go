package service

import (
	"testing"

	"github.com/egoist/mygo"
)

func TestSizedWindow(t *testing.T) {
	area := mygo.Rectangle{X: 0, Y: 0, Width: 2560, Height: 1400} // 4K at 150 %
	b := mygo.Rectangle{X: 600, Y: 300, Width: 1280, Height: 780}
	// The picture is 1920x924 pixels now, the film 1920x1080.
	r, ok := sizedWindow(b, area, 1.5, 0, 1080-924)
	if !ok || r.Width != 1280 || r.Height != 884 || r.Y != 248 {
		t.Fatal(r, ok)
	}
	// Twice that is higher than the screen with the bars.
	if _, ok := sizedWindow(b, area, 1.5, 1920, 2160-924); ok {
		t.Fatal("4K pixels and the bars fit no 4K screen")
	}
	// Smaller than the window may be.
	if _, ok := sizedWindow(b, area, 1.5, -1280, -560); ok {
		t.Fatal("too small")
	}
	// Near the edge it is moved in.
	b.X, b.Y = 1500, 700
	if r, ok = sizedWindow(b, area, 1.5, 300, 300); !ok || r.X+r.Width > 2560 || r.Y+r.Height > 1400 {
		t.Fatal(r, ok)
	}
}

func TestFilmFit(t *testing.T) {
	// A 4K screen, 246 pixels of bars, the smallest window 1140 × 690.
	fit := func(w, h float64) float64 { return filmFit(w, h, 0, 246, 3840, 2100, 1140, 690) }
	if k := fit(1920, 1080); k != 1 {
		t.Errorf("1080p fits as it is: %v", k)
	}
	if k := fit(3840, 2160); k >= 1 || 2160*k+246 > 2100.5 || 2160*k+246 < 2099 {
		t.Errorf("4K as large as the screen allows: %v", k)
	}
	if k := fit(3840, 1600); k != 1 {
		t.Errorf("a wide 4K film fits: %v", k)
	}
	if k := fit(640, 360); 640*k < 1140 || 640*k > 1141 {
		t.Errorf("a small film fills the smallest window: %v", k)
	}
	if k := fit(1080, 1920); 1920*k+246 > 2100.5 {
		t.Errorf("an upright film stays on the screen: %v", k)
	}
	// Taller than the smallest window's shape allows: the screen decides.
	if k := fit(400, 4000); 4000*k+246 > 2100.5 {
		t.Errorf("a very tall one, too: %v", k)
	}
}

func TestFittedWindow(t *testing.T) {
	type size struct{ w, h int }
	for _, c := range []struct {
		name   string
		b      mygo.Rectangle // the window now
		area   mygo.Rectangle
		scale  float64
		hw, hh float64 // its picture
		films  map[[2]float64]size
	}{
		{"MacBook", mygo.Rectangle{X: 107, Y: 45, Width: 1521, Height: 998}, mygo.Rectangle{Y: 45, Width: 1736, Height: 998}, 2, 3042, 1711, map[[2]float64]size{
			{1920, 1080}: {960, 682},
			{1080, 1920}: {playerMinW, 998},
			{1000, 2000}: {playerMinW, 998},
			{400, 4000}:  {playerMinW, 998},
			{4000, 400}:  {1736, playerMinH},
		}},
		{"4K at 150 %", mygo.Rectangle{X: 600, Y: 300, Width: 1280, Height: 780}, mygo.Rectangle{Width: 2560, Height: 1400}, 1.5, 1920, 924, map[[2]float64]size{
			{1920, 1080}: {1280, 884},
			{1080, 1920}: {playerMinW, 1400},
		}},
		{"1080p at 100 %", mygo.Rectangle{X: 300, Y: 100, Width: 1280, Height: 884}, mygo.Rectangle{Width: 1920, Height: 1040}, 1, 1280, 720, map[[2]float64]size{
			{1080, 1920}: {playerMinW, 1040},
			{640, 360}:   {playerMinW, 591},
		}},
	} {
		for f, want := range c.films {
			r, w, h, ok := fittedWindow(c.b, c.area, c.scale, c.hw, c.hh, f[0], f[1])
			if !ok || r.Width != want.w || r.Height != want.h {
				t.Errorf("%s, %v: %+v (picture %v × %v) %v, want %v", c.name, f, r, w, h, ok, want)
			}
		}
	}
}
