package mpv

import "testing"

func TestScalingFor(t *testing.T) {
	for _, c := range []struct {
		name         string
		w, h         int
		fps, speed   float64
		shown        float64
		light, crude bool
	}{
		{"4K60 in a window", 3840, 2160, 60, 1, 2700, true, true},
		{"4K60 full screen", 3840, 2160, 59.94, 1, 3840, true, true},
		{"4K60, small window", 3840, 2160, 60, 1, 1500, true, false},
		{"4K24", 3840, 2160, 23.976, 1, 2700, false, false},
		{"4K30", 3840, 2160, 30, 1, 2700, false, false},
		{"4K24 at double speed", 3840, 2160, 24, 2, 2700, true, true},
		{"4K60 slowed down", 3840, 2160, 60, 0.5, 2700, true, true},
		{"wide 4K60", 3840, 1600, 60, 1, 3840, true, true},
		{"1080p60", 1920, 1080, 60, 1, 1200, false, false},
		{"rate unknown", 3840, 2160, 0, 1, 2700, false, false},
	} {
		if got := scalingFor(c.w, c.h, c.fps, c.speed, c.shown); got != (scaling{c.light, c.crude}) {
			t.Errorf("%s: %+v", c.name, got)
		}
	}
}
