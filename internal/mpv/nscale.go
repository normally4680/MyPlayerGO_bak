package mpv

import (
	"encoding/json"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/nscale"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

/*
 * 影视放大: CB1 NScale (package nscale), upscaling for live-action films on
 * any card. A shader fits one film size, and some (the full model for 720p and
 * 480p) one size on screen too, so the list follows both: once the size rests,
 * the fitted shader is made (a file in the cache folder), compiled in another
 * mpv where that takes long (nscale_windows.go), and only then put into the
 * player's list. While the window is being dragged none of them runs, the
 * renderer scales as it does without: one for another size on screen doesn't by
 * itself, one that serves every size is taken out meanwhile.
 *
 * All of it is part of 画质增强's watcher (syncEnhance), which doesn't run
 * unless something is chosen.
 */

// nscaleModels are Enhance.NScale's choices.
var nscaleModels = map[string]string{"fast": nscale.Fast, "full": nscale.Full}

// NScaleDir is where 画面增强 keeps the published shaders, unchanged.
func NScaleDir(dataDir string) string { return filepath.Join(Anime4KDir(dataDir), "nscale") }

// NScaleInstalled says the shaders are there (a 画面增强 from before 1.1 has
// none).
func NScaleInstalled(dataDir string) bool {
	return filesPresent(NScaleDir(dataDir), nscale.Files())
}

// nscaleCache is where the fitted shaders go.
func (c *Controller) nscaleCache() string { return filepath.Join(c.dataDir(), "cache", "nscale") }

// nscaleKeep is how many sizes on screen stay in mpv's list, where a shader
// fits one only: going to full screen and back changes nothing then. nscaleFiles is how many files stay in
// the cache.
const (
	nscaleKeep  = 3
	nscaleFiles = 60
)

// nscaleRun is what of it is in place (enhRun.mu guards it).
type nscaleRun struct {
	mode string // the choice all of this is for
	// in are the shaders in mpv's list, for a film of this kind and size.
	in     []nscaleShader
	signal string
	film   nscale.Size
	// next is a size that has to rest for a tick.
	next nscale.Plan
	// compiled has what mpv's shader cache holds already, compiling what is on
	// its way there.
	compiled  map[string]bool
	compiling string
	watch     nscaleWatch
	off       nscaleOff
}

type nscaleShader struct {
	plan nscale.Plan
	path string
}

func (n *nscaleRun) paths() []string {
	var out []string
	for _, s := range n.in {
		out = append(out, s.path)
	}
	return out
}

// has says the plan's shader is in the list.
func (n *nscaleRun) has(p nscale.Plan) bool {
	return slices.ContainsFunc(n.in, func(s nscaleShader) bool { return s.plan.Name() == p.Name() })
}

// put adds a shader. One that serves every size on screen stands alone, or the
// film would go through two.
func (n *nscaleRun) put(p nscale.Plan, path string) {
	var keep []nscaleShader
	if !p.Shared() {
		n.dropShared()
		keep = slices.Clone(n.in[max(0, len(n.in)-nscaleKeep+1):])
	}
	n.in = append(keep, nscaleShader{p, path})
}

func (n *nscaleRun) dropShared() {
	n.in = slices.DeleteFunc(slices.Clone(n.in), func(s nscaleShader) bool { return s.plan.Shared() })
}

// clear takes the shaders out (syncEnhance then sends the list).
func (n *nscaleRun) clear() {
	n.in, n.signal, n.film, n.next = nil, "", nscale.Size{}, nscale.Plan{}
	n.watch.again()
}

/* ---------- What the film is ---------- */

// nscalePicture is what mpv says of the picture it draws (video-out-params:
// after the filters, one of which may have changed its size or its kind).
type nscalePicture struct {
	W        int    `json:"w"`
	H        int    `json:"h"`
	CropW    int    `json:"crop-w"`
	CropH    int    `json:"crop-h"`
	Format   string `json:"pixelformat"`
	HwFormat string `json:"hw-pixelformat"`
	Matrix   string `json:"colormatrix"`
	Levels   string `json:"colorlevels"`
	Gamma    string `json:"gamma"`
	Prim     string `json:"primaries"`
	Rotate   int    `json:"rotate"`
}

// nscaleSignal is the model that was made for the brightness the shader gets:
// the film's coded one, before anything is done to its colours. "" for none.
//
//   - SDR and HDR10 (with HDR10+ too, whose metadata lies beside the picture):
//     theirs, in the usual range of video.
//   - HLG: none was made for its curve.
//   - Dolby Vision: the base layer as it is coded; the metadata is applied
//     later. It is HDR10 in profile 7 and mostly in profile 8, whose others
//     stand on HLG (8.4) or SDR (8.2). Profile 5's isn't brightness in that
//     sense (IPT), and it isn't always marked as another range.
//   - What comes from the Dolby Vision or RTX HDR filter is RGB: there is no
//     brightness plane at all.
func nscaleSignal(p nscalePicture, dovi int, pqBase bool) string {
	if p.Levels != "limited" {
		return ""
	}
	switch p.Matrix {
	case "bt.601", "bt.709", "smpte-240m", "bt.2020-ncl":
	case "dolbyvision":
		if dovi == 7 || dovi == 8 && pqBase {
			return nscale.HDR
		}
		return ""
	default:
		return ""
	}
	switch p.Gamma {
	case "pq":
		return nscale.HDR
	case "bt.1886", "srgb", "gamma2.2", "gamma2.4":
		return nscale.SDR
	}
	return ""
}

// nscaleSizes are the size the shader runs at (the picture's area in the
// window, as the renderer counts it: a film turned by 90 degrees is scaled
// lying) and how much the film is enlarged.
func nscaleSizes(p nscalePicture, osd osdDims) (shown nscale.Size, enlarged float64) {
	w, h := osd.W-osd.ML-osd.MR, osd.H-osd.MT-osd.MB
	vw := osd.W - math.Max(0, osd.ML) - math.Max(0, osd.MR)
	vh := osd.H - math.Max(0, osd.MT) - math.Max(0, osd.MB)
	if p.Rotate%180 != 0 {
		w, h, vw, vh = h, w, vh, vw
	}
	cw, ch := p.CropW, p.CropH
	if cw <= 0 || ch <= 0 {
		cw, ch = p.W, p.H
	}
	if cw <= 0 || ch <= 0 || w <= 0 || h <= 0 || vw <= 0 || vh <= 0 {
		return nscale.Size{}, 0
	}
	return nscale.Size{W: int(vw), H: int(vh)}, math.Sqrt(w * h / float64(cw*ch))
}

// nscaleFrom is from how much enlargement it runs, as VSR (vsrScale).
const nscaleFrom = 1.1

/* ---------- Keeping it in step ---------- */

// syncNScale decides which shaders belong in the list now. r.mu is held.
func (c *Controller) syncNScale(r *enhRun, cc *cmdConn, force bool) {
	n := &r.nscale
	if r.want.NScale != n.mode {
		n.clear()
		n.mode, n.off = r.want.NScale, nscaleOff{}
	}
	if n.mode == "" {
		c.setNScaleOff("")
		return
	}
	var pic nscalePicture
	raw, err := cc.call(time.Second, "get_property", "video-out-params")
	if err != nil || json.Unmarshal(raw, &pic) != nil || pic.W <= 0 || pic.H <= 0 {
		return // between two films
	}
	c.mu.Lock()
	osd, s := c.osd, &c.snap
	dovi := s.DoviProfile
	// (Read from the film itself; mpv doesn't say it. A media server's film
	// isn't read twice, so its profile 8 stays unknown and is left alone.)
	pqBase := c.dovi.path == s.Path && c.dovi.info.PQBase
	image := vfs.IsImageFile(c.source.Path)
	steady := s.Playing && !s.Seeking && !s.Loading && !s.Buffering
	speed := math.Max(s.Speed, 0.01)
	c.mu.Unlock()
	if image || c.VrEnabled() {
		n.clear()
		c.setNScaleOff("")
		return
	}
	signal := nscaleSignal(pic, dovi, pqBase)
	if signal == "" {
		n.clear()
		c.setNScaleOff("film")
		return
	}
	film := nscale.Size{W: pic.W, H: pic.H}
	if signal != n.signal || film != n.film {
		n.clear()
		n.signal, n.film = signal, film
	}
	number := func(name string) float64 {
		raw, err := cc.call(time.Second, "get_property", name)
		if err != nil {
			return 0
		}
		return rawFloat(raw)
	}
	fps := number("estimated-vf-fps")
	if fps <= 0 {
		fps = number("container-fps")
	}
	fps *= speed
	load := float64(film.W*film.H) * fps
	if why := n.off.why(load); why != "" {
		n.in = nil
		n.watch.again()
		c.setNScaleOff(why)
		return
	}
	c.setNScaleOff("")

	shown, enlarged := nscaleSizes(pic, osd)
	plan, ok := nscale.PlanFor(nscaleModels[n.mode], signal, film, shown)
	if enlarged < nscaleFrom || !ok {
		n.dropShared() // it would run at any size
		n.next = nscale.Plan{}
		n.watch.again()
		return
	}
	if n.has(plan) {
		if n.next != plan {
			// The window changes: out until it rests. Drawn at each size on
			// the way, it would have the renderer hold twice the memory.
			n.next = plan
			n.watch.again()
			n.dropShared()
			return
		}
		look := func() nscaleLook {
			l := nscaleLook{drops: number("frame-drop-count"), fps: fps}
			raw, err := cc.call(time.Second, "get_property", "vo-passes")
			if err == nil {
				l.runs, l.cost = nscalePasses(raw)
			}
			c.mu.Lock()
			l.errors = c.shaderErrors
			c.mu.Unlock()
			return l
		}
		why := n.watch.see(time.Now(), steady, look)
		if why == "" {
			return
		}
		n.in = nil
		n.watch.again()
		if why == "slow" {
			n.off.load = load
			c.Notify(i18n.T("mpv.nscale.slow"))
		} else {
			n.off.failed = true
			c.Notify(i18n.T("mpv.nscale.failed"))
		}
		c.setNScaleOff(why)
		return
	}
	if plan != n.next && !force {
		n.next = plan // the size has to rest
		return
	}
	n.next = plan
	path, err := c.fitNScale(plan)
	if err != nil {
		n.off.failed = true
		c.Notify(i18n.T("mpv.nscale.failed"))
		c.setNScaleOff("failed")
		return
	}
	if key := plan.Compiles() + "|" + pic.format(); !n.compiled[key] {
		if n.compiling == "" {
			n.compiling = key
			cache := ""
			if raw, err := cc.call(time.Second, "get_property", "gpu-shader-cache-dir"); err == nil {
				cache = rawString(raw)
			}
			go func() {
				c.compileNScale(plan, path, pic, cache)
				r.mu.Lock()
				if n.compiled == nil {
					n.compiled = map[string]bool{}
				}
				n.compiled[key], n.compiling = true, ""
				r.mu.Unlock()
				c.syncEnhance(r, false)
			}()
		}
		return
	}
	c.hearShaders()
	n.put(plan, path)
	c.mu.Lock()
	n.watch = nscaleWatch{errors: c.shaderErrors}
	c.mu.Unlock()
}

// format is the frames' real pixel format.
func (p nscalePicture) format() string {
	if p.HwFormat != "" {
		return p.HwFormat
	}
	return p.Format
}

// fitNScale is the fitted shader's file, made when it isn't there yet. A name
// stands for one text: mpv reads a file once.
func (c *Controller) fitNScale(p nscale.Plan) (string, error) {
	dir := c.nscaleCache()
	path := filepath.Join(dir, p.Name())
	if fi, err := os.Stat(path); err == nil && fi.Size() > 0 {
		now := time.Now()
		_ = os.Chtimes(path, now, now)
		return path, nil
	}
	text, err := p.Text(NScaleDir(c.dataDir()))
	if err != nil {
		return "", err
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, text, 0o644); err != nil {
		return "", err
	}
	if err := os.Rename(tmp, path); err != nil {
		return "", err
	}
	pruneFiles(dir, nscaleFiles)
	return path, nil
}

// pruneFiles leaves the newest keep files in dir.
func pruneFiles(dir string, keep int) {
	es, _ := os.ReadDir(dir)
	type file struct {
		name string
		at   time.Time
	}
	var fs []file
	for _, e := range es {
		if fi, err := e.Info(); err == nil && fi.Mode().IsRegular() {
			fs = append(fs, file{e.Name(), fi.ModTime()})
		}
	}
	slices.SortFunc(fs, func(a, b file) int { return b.at.Compare(a.at) })
	for i := keep; i < len(fs); i++ {
		_ = os.Remove(filepath.Join(dir, fs[i].name))
	}
}

/* ---------- A card that can't do it ---------- */

// nscaleOff is why it isn't used although it is chosen.
type nscaleOff struct {
	failed bool
	// load is the least a film asked of the card (pixels a second) when it
	// couldn't keep up; 0: it could.
	load float64
}

func (o nscaleOff) why(load float64) string {
	switch {
	case o.failed:
		return "failed"
	case o.load > 0 && load > o.load*0.9:
		return "slow"
	}
	return ""
}

// The watch looks at mpv's own numbers every two seconds.
const (
	nscaleWarmup  = 3 * time.Second // after a start, a seek or a new size
	nscaleWindow  = 2 * time.Second
	nscaleSlow    = 3 // windows in a row
	nscaleMissing = 4
)

// nscaleLook is one look: the frames mpv has dropped so far and how many a
// second it should show, whether the shader draws and what a frame costs the
// card (seconds, 0: not known), and the shader errors in mpv's log so far.
type nscaleLook struct {
	drops, fps, cost float64
	runs             bool
	errors           int64
}

type nscaleWatch struct {
	placed, at    time.Time
	drops         float64
	slow, missing int   // windows in a row
	errors        int64 // before it was put in
}

// again starts over: another size or film, a seek.
func (w *nscaleWatch) again() { *w = nscaleWatch{errors: w.errors} }

// see returns "failed" when mpv left the shader out, "slow" when frames are
// dropped because the card is busy drawing, else "". steady: the film plays,
// no seek and no wait for data.
func (w *nscaleWatch) see(now time.Time, steady bool, look func() nscaleLook) string {
	if !steady || w.placed.IsZero() {
		w.again()
		w.placed = now
		return ""
	}
	if now.Sub(w.placed) < nscaleWarmup || now.Sub(w.at) < nscaleWindow {
		return ""
	}
	l, was := look(), *w
	w.at, w.drops = now, l.drops
	if !l.runs {
		// (Shaders mpv refused once it leaves out without a word.)
		if w.missing++; l.errors > w.errors || w.missing >= nscaleMissing {
			return "failed"
		}
		w.slow = 0
		return ""
	}
	w.missing = 0
	if was.at.IsZero() {
		return "" // the first look only counts
	}
	due := l.fps * now.Sub(was.at).Seconds()
	dropped := l.drops - was.drops
	if dropped < 0 {
		dropped = l.drops // mpv counts anew for each file, and each round of a loop
	}
	busy := l.cost == 0 || l.cost*l.fps > 0.7
	if due <= 0 || !busy || dropped < due*0.03 {
		w.slow = 0
		return ""
	}
	if w.slow++; w.slow >= nscaleSlow {
		return "slow"
	}
	return ""
}

// nscalePasses reads mpv's vo-passes: whether the shader is among them, and
// what all of them take, in seconds.
func nscalePasses(raw []byte) (runs bool, cost float64) {
	var p struct {
		Fresh []struct {
			Desc string  `json:"desc"`
			Avg  float64 `json:"avg"`
		} `json:"fresh"`
	}
	if json.Unmarshal(raw, &p) != nil {
		return false, 0
	}
	for _, x := range p.Fresh {
		runs = runs || strings.Contains(x.Desc, "CB1 NScale")
		cost += x.Avg / 1e9
	}
	return runs, cost
}

// setNScaleOff tells the pages why it isn't at work: "failed", "slow", "film"
// (a kind of picture the models aren't made for) or "".
func (c *Controller) setNScaleOff(why string) {
	c.mu.Lock()
	if c.snap.NScaleOff != why {
		c.snap.NScaleOff, c.dirty = why, true
	}
	c.mu.Unlock()
}
