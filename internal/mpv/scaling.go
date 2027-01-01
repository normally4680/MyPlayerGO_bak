package mpv

// 4K at a high frame rate leaves a laptop's graphics card little time: each
// of mpv's scaling passes goes over the whole picture, and the usual five of a
// window smaller than the film took ten milliseconds of the sixteen a frame
// has on a Radeon 880M (two with the lighter ones here). Such films get
// lighter scaling; at that many pixels it doesn't show. All others keep mpv's.

// heavyPixels is from how many pixels a second a film is heavy: 4K from 37
// frames a second, or 24 played at 1.5×.
const heavyPixels = 300e6

type scaling struct {
	light  bool // chroma and the downscaler's extras
	coarse bool // the downscaler too: not below half the size, where it flickers
}

func scalingFor(w, h int, fps, speed, shownW float64) scaling {
	light := float64(w)*float64(h)*fps*max(1, speed) >= heavyPixels
	return scaling{light: light, coarse: light && (shownW <= 0 || shownW*2 >= float64(w))}
}

func (s scaling) props() [][2]any {
	chroma, down, extras := "", "hermite", true // mpv's defaults
	if s.light {
		chroma, extras = "bilinear", false
	}
	if s.coarse {
		down = "bilinear"
	}
	return [][2]any{{"cscale", chroma}, {"dscale", down}, {"linear-downscaling", extras}, {"correct-downscaling", extras}}
}

// applyScaling follows the film, its speed and the picture's size.
func (c *Controller) applyScaling() {
	c.scaleMu.Lock()
	defer c.scaleMu.Unlock()
	c.mu.Lock()
	w, h := c.snap.VideoWidth, c.snap.VideoHeight
	shown := c.osd.W - max(0, c.osd.ML) - max(0, c.osd.MR)
	if c.snap.VideoRotate%180 != 0 {
		shown = c.osd.H - max(0, c.osd.MT) - max(0, c.osd.MB)
	}
	want := scalingFor(w, h, c.fileFPS, c.snap.Speed, shown)
	same := want == c.scaling
	c.scaling = want
	c.mu.Unlock()
	if same {
		return
	}
	for _, p := range want.props() {
		_ = c.send("set_property", p[0], p[1])
	}
}
