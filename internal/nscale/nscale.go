// Package nscale fits the CB1 NScale shaders (Developed by CroqueMr,
// https://github.com/CroqueMr/CB1-NScale, CC BY-ND 4.0 with a permission for
// equivalent technical ports) to a film's size and the size it is shown at.
//
// The shaders come as they were published, each made for one size (1080p,
// 720p or 480p to 3840x2160). What depends on the size is only the bookkeeping
// around the network: when a pass runs, how large its textures and buffers
// are, where a pixel lies in them, and the last step from twice the film's
// size to the size on screen. Those lines are written anew here; no learned
// number and no calculation of the network is touched. The published shaders
// stay on disk unchanged, the fitted ones are made on the user's computer.
//
// The code was written for MyPlayerGO from UNIVERSAL.md, which asks hosts for
// such a port, and the shaders' own text. It isn't a copy of the project's
// nscale_geometry.py, which carries no licence notice, but it was written
// knowing it: which model goes with which size, and the size of the HDR
// models' block, are that tool's, so that both give the same text byte for
// byte (nscale_test.go).
package nscale

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// The models: the full one, and the lighter one.
const (
	Full = "nscale"
	Fast = "nscale-fast"
)

// What a shader was trained on: SDR, or PQ (HDR10).
const (
	SDR = "sdr"
	HDR = "hdr10"
)

// Version is the published release the shaders are from.
const Version = "1.0"

// Size is a width and a height in pixels.
type Size struct{ W, H int }

func (s Size) times(n int) Size { return Size{s.W * n, s.H * n} }
func (s Size) area() int        { return s.W * s.H }

var uhd = Size{3840, 2160}

// tier is one published size of the models.
type tier struct {
	name string
	from Size
	// fast is how many times the film's size the lighter model makes (the full
	// one always makes twice); layers and fastLayers are how many layers of
	// four numbers a pixel has in the two networks.
	fast, layers, fastLayers int
}

var tiers = []tier{
	{"480p", Size{854, 480}, 4, 5, 5},
	{"720p", Size{1280, 720}, 3, 3, 5},
	{"1080p", Size{1920, 1080}, 2, 2, 3},
}

// tierFor is the published size nearest to a film's, on a scale of ratios. A
// film with bars cut off counts by its longer side: 1920x800 is 1080p.
func tierFor(film Size) tier {
	long, short := max(film.W, film.H), min(film.W, film.H)
	lines := max(9*long, 16*short) // sixteenths of a line
	for i, t := range tiers[:len(tiers)-1] {
		if lines*lines < 256*t.from.H*tiers[i+1].from.H {
			return t
		}
	}
	return tiers[len(tiers)-1]
}

// Plan is a shader for one film size and one size on screen.
type Plan struct {
	Model, Signal string
	Film, Shown   Size
	tier          tier
}

// Limits every card with compute shaders keeps (Direct3D 11 asks for them).
const (
	maxTexture = 16384
	maxBuffer  = 128 << 20
)

// PlanFor is the shader for a film of that size shown at that one; ok is false
// when no card has to be able to do it.
func PlanFor(model, signal string, film, shown Size) (p Plan, ok bool) {
	if model != Full && model != Fast || signal != SDR && signal != HDR ||
		film.W <= 0 || film.H <= 0 || shown.W <= 0 || shown.H <= 0 ||
		max(film.W, film.H, shown.W, shown.H) > maxTexture {
		return Plan{}, false
	}
	p = Plan{Model: model, Signal: signal, Film: film, Shown: shown, tier: tierFor(film)}
	made := p.made()
	if max(made.W, made.H) > maxTexture {
		return Plan{}, false
	}
	if model == Fast {
		return p, film.H*p.tier.fastLayers <= maxTexture
	}
	if film.area()*p.tier.layers*8 > maxBuffer || p.resizes() && made.area()*4 > maxBuffer {
		return Plan{}, false
	}
	return p, true
}

// made is the size of the picture the network makes.
func (p Plan) made() Size {
	if p.Model == Fast {
		return p.Film.times(p.tier.fast)
	}
	return p.Film.times(2)
}

// published says the shader fits as it was published.
func (p Plan) published() bool { return p.Film == p.tier.from && p.Shown == uhd }

// resizes says the shader itself takes the network's picture to the size on
// screen. The full models for 720p and 480p do, to a larger one; to a smaller
// one the renderer does it better, as it does for all the others.
func (p Plan) resizes() bool {
	m := p.made()
	return p.Model == Full && p.tier.name != "1080p" && p.Shown != m && p.Shown.W >= m.W && p.Shown.H >= m.H
}

// file is the published shader (one of Files).
func (p Plan) file() string { return path.Join("models", p.Model, p.tier.name, p.Signal+".glsl") }

// Shared says one text serves every size on screen: only the condition when to
// run names it. The renderer keeps each shader it has read, with its buffers
// (67 MB for a 1080p film), until the player closes, so that a text for each
// size of the window would fill the memory.
func (p Plan) Shared() bool { return !p.resizes() }

// Name is a file name that tells the fitted shaders apart (Text).
func (p Plan) Name() string {
	if p.Shared() {
		return fmt.Sprintf("%s-%s-%s-%dx%d.glsl", p.Model, Version, p.Signal, p.Film.W, p.Film.H)
	}
	return fmt.Sprintf("%s-%s-%s-%dx%d-%dx%d.glsl", p.Model, Version, p.Signal, p.Film.W, p.Film.H, p.Shown.W, p.Shown.H)
}

// Compiles names what the card compiles: shaders that differ only in when they
// run share it.
func (p Plan) Compiles() string {
	if p.resizes() {
		return p.Name()
	}
	return fmt.Sprintf("%s-%s-%dx%d", p.Model, p.Signal, p.Film.W, p.Film.H)
}

// ErrChanged: a shader isn't the one that was published.
var ErrChanged = errors.New("CB1 NScale: not the published shader")

// Shader is the shader's text; dir is where the published ones are.
func (p Plan) Shader(dir string) ([]byte, error) {
	raw, err := os.ReadFile(filepath.Join(dir, filepath.FromSlash(p.file())))
	if err != nil {
		return nil, err
	}
	if err := Check(p.file(), raw); err != nil {
		return nil, err
	}
	if p.published() {
		return raw, nil
	}
	return p.fit(raw)
}

// Text is Shader as the player uses it: a shared one runs whenever the film has
// its size. Whoever puts it in decides when it is worth it.
func (p Plan) Text(dir string) ([]byte, error) {
	raw, err := p.Shader(dir)
	if err != nil || !p.Shared() {
		return raw, err
	}
	if !reWhen.Match(raw) {
		return nil, fmt.Errorf("%w: %s", ErrChanged, reWhen)
	}
	return reWhen.ReplaceAll(raw, fmt.Appendf(nil, "//!WHEN LUMA.w %d = LUMA.h %d = *", p.Film.W, p.Film.H)), nil
}

// Files are what is shipped, as slash paths under one folder: the shaders and
// their licence, the permission to port them and whom to credit.
func Files() []string {
	out := []string{"LICENSE", "NOTICE.md", "PORTING.md"}
	for _, m := range []string{Full, Fast} {
		for _, t := range tiers {
			for _, s := range []string{SDR, HDR} {
				out = append(out, path.Join("models", m, t.name, s+".glsl"))
			}
		}
	}
	return out
}

// Source is where a file was published.
func Source(name string) string {
	return "https://raw.githubusercontent.com/CroqueMr/CB1-NScale/e83e03aa93abe17dc38c5b490a0abb47631e7219/" + name
}

// Check says whether raw is the file name as it was published.
func Check(name string, raw []byte) error {
	sum := sha256.Sum256(raw)
	if want := published[name]; want == "" || hex.EncodeToString(sum[:]) != want {
		return fmt.Errorf("%w: %s", ErrChanged, name)
	}
	return nil
}

/* ---------- Fitting ---------- */

// rule rewrites one kind of line that depends on the size. n is how often it
// has to be there (-1: at least once): a shader that looks otherwise than
// expected is an error, never a wrong picture.
type rule struct {
	find *regexp.Regexp
	n    int
	put  func(m []string) string
}

func (p Plan) fit(raw []byte) ([]byte, error) {
	s := string(raw)
	if p.Model == Full && p.tier.name != "1080p" && !p.resizes() {
		var err error
		if s, err = withoutResize(s); err != nil {
			return nil, err
		}
	}
	for _, r := range p.rules() {
		n := 0
		s = r.find.ReplaceAllStringFunc(s, func(found string) string {
			n++
			return r.put(r.find.FindStringSubmatch(found))
		})
		if n == 0 || r.n >= 0 && n != r.n {
			return nil, fmt.Errorf("%w: %s, %d times", ErrChanged, r.find, n)
		}
	}
	return []byte(s), nil
}

var (
	reWhen   = regexp.MustCompile(`//!WHEN LUMA\.w \d+ = LUMA\.h \d+ = \* OUTPUT\.w \d+ = \* OUTPUT\.h \d+ = \*`)
	reExtent = regexp.MustCompile(`const ivec2 extent=ivec2\(\d+,\d+\);`)
	reWidth  = regexp.MustCompile(`//!WIDTH \d+`)
	reHeight = regexp.MustCompile(`//!HEIGHT \d+`)

	// Fast: the layers lie below each other in one texture, and the larger
	// models write their picture block by block.
	reLayer = regexp.MustCompile(`ivec2\(p\.x,p\.y\+(\d+)\)`)
	reBlock = regexp.MustCompile(`lessThan\(p0,ivec2\(\d+,\d+\)\)`)

	// Full: the layers are in two buffers, the picture before the last step in
	// a third.
	reLayers  = regexp.MustCompile(`//!VAR uvec2 ([ab])\[\d+\]`)
	rePicture = regexp.MustCompile(`//!VAR float xx\[\d+\]`)
	reWrite   = regexp.MustCompile(`xx\[\(p\.y\*2\+([01])\)\*\d+\+p\.x\*2\+([01])\]=`)
	reEdge    = regexp.MustCompile(`clamp\(p,ivec2\(0\),ivec2\(\d+,\d+\)\);return xx\[q\.y\*\d+\+q\.x\];`)
	reShown   = regexp.MustCompile(`greaterThanEqual\(p,ivec2\(\d+,\d+\)\)`)
	reRatio   = regexp.MustCompile(`vec2\(\d+\.0/\d+\.0,\d+\.0/\d+\.0\)`)

	// HDR: that step reads what 16x16 pixels need of the picture into a block
	// of its own first.
	reTile      = regexp.MustCompile(`shared float tile\[\d+\];`)
	reTileFill  = regexp.MustCompile(`index<\d+;index\+=256\)tile\[index\]=pixel\(`)
	reTileIndex = regexp.MustCompile(`index%\d+,index/\d+`)
	reTileRow   = regexp.MustCompile(`\(a\.y\+j\)\*\d+\+a\.x`)
)

func (p Plan) rules() []rule {
	film, shown, made := p.Film, p.Shown, p.made()
	is := func(format string, a ...any) func([]string) string {
		text := fmt.Sprintf(format, a...)
		return func([]string) string { return text }
	}
	rules := []rule{
		{reWhen, -1, is("//!WHEN LUMA.w %d = LUMA.h %d = * OUTPUT.w %d = * OUTPUT.h %d = *", film.W, film.H, shown.W, shown.H)},
		{reExtent, -1, is("const ivec2 extent=ivec2(%d,%d);", film.W, film.H)},
		{reWidth, 1, is("//!WIDTH %d", made.W)},
		{reHeight, 1, is("//!HEIGHT %d", made.H)},
	}
	if p.Model == Fast {
		rules = append(rules, rule{reLayer, 2 * p.tier.fastLayers, func(m []string) string {
			y, _ := strconv.Atoi(m[1])
			return fmt.Sprintf("ivec2(p.x,p.y+%d)", y/p.tier.from.H*film.H)
		}})
		if p.tier.fast > 2 {
			rules = append(rules, rule{reBlock, 1, is("lessThan(p0,ivec2(%d,%d))", made.W, made.H)})
		}
		return rules
	}
	rules = append(rules, rule{reLayers, 2, func(m []string) string {
		return fmt.Sprintf("//!VAR uvec2 %s[%d]", m[1], film.area()*p.tier.layers)
	}})
	if !p.resizes() {
		return rules
	}
	ratios := 1
	if p.Signal == HDR {
		ratios = 2
	}
	rules = append(rules,
		rule{rePicture, 1, is("//!VAR float xx[%d]", made.area())},
		rule{reWrite, 4, func(m []string) string {
			return fmt.Sprintf("xx[(p.y*2+%s)*%d+p.x*2+%s]=", m[1], made.W, m[2])
		}},
		rule{reEdge, 1, is("clamp(p,ivec2(0),ivec2(%d,%d));return xx[q.y*%d+q.x];", made.W-1, made.H-1, made.W)},
		rule{reShown, 1, is("greaterThanEqual(p,ivec2(%d,%d))", shown.W, shown.H)},
		rule{reRatio, ratios, is("vec2(%d.0/%d.0,%d.0/%d.0)", made.W, shown.W, made.H, shown.H)})
	if p.Signal == HDR {
		// 16 pixels on screen span 15 steps in the picture, rounded up; four
		// more pixels for the kernel and one for rounding.
		span := func(made, shown int) int { return (15*made+shown-1)/shown + 5 }
		w, h := span(made.W, shown.W), span(made.H, shown.H)
		rules = append(rules,
			rule{reTile, 1, is("shared float tile[%d];", w*h)},
			rule{reTileFill, 1, is("index<%d;index+=256)tile[index]=pixel(", w*h)},
			rule{reTileIndex, 1, is("index%%%d,index/%d", w, w)},
			rule{reTileRow, 1, is("(a.y+j)*%d+a.x", w)})
	}
	return rules
}

var (
	reBuffer = regexp.MustCompile(`//!BUFFER CB1_X\r?\n//!STORAGE\r?\n//!VAR float xx\[\d+\]\r?\n\r?\n`)
	reBind   = regexp.MustCompile(`//!BIND CB1_X\r?\n`)
	reSave   = regexp.MustCompile(`//!SAVE CB1_DISPATCH\r?\n`)
	reAssign = regexp.MustCompile(`xx\[\(p\.y\*2\+([01])\)\*\d+\+p\.x\*2\+([01])\]=(.+?);`)
	reCode   = regexp.MustCompile(`imageStore\(out_image,p,vec4\(clamp\(y\*(.+?),0,0,1\)\);`)
)

// withoutResize leaves out the last step: the pass before it, which kept the
// network's picture in a buffer for it, gives the picture itself, as the
// brightness code that step would have given.
func withoutResize(s string) (string, error) {
	const pass = "//!HOOK LUMA"
	last := strings.LastIndex(s, pass)
	code := reCode.FindStringSubmatch(s[max(last, 0):])
	if last < 0 || code == nil {
		return "", ErrChanged
	}
	s = s[:last]
	before := strings.LastIndex(s, pass)
	if before < 0 {
		return "", ErrChanged
	}
	head, tail := s[:before], s[before:]
	if len(reBuffer.FindAllString(head, -1)) != 1 || len(reBind.FindAllString(tail, -1)) != 1 ||
		len(reSave.FindAllString(tail, -1)) != 1 || len(reAssign.FindAllString(tail, -1)) != 4 {
		return "", ErrChanged
	}
	head = reBuffer.ReplaceAllString(head, "")
	tail = reBind.ReplaceAllString(tail, "")
	tail = reSave.ReplaceAllString(tail, "")
	tail = reAssign.ReplaceAllStringFunc(tail, func(found string) string {
		m := reAssign.FindStringSubmatch(found)
		return fmt.Sprintf("imageStore(out_image,p*2+ivec2(%s,%s),vec4(clamp((%s)*%s,0,0,1));", m[2], m[1], m[3], code[1])
	})
	return head + tail, nil
}

// published are the SHA-256 sums of the published files.
var published = map[string]string{
	"LICENSE":                             "9cc97638cf0185884ac800144b6246c7772f94ff2cc70686afa9574aaea4fa2b",
	"NOTICE.md":                           "a95de290778a53d9d6ed7ac2acca1845b399492ba9b842024663e5507552cdc8",
	"PORTING.md":                          "7b68927fbc45526e4a48a9bd8273774ce7a48e3c2b9cd872a7c23bdf5385de54",
	"models/nscale-fast/1080p/hdr10.glsl": "f1fa21a1c848be2422c19a632bfe0fe6162902abde7cacb5c5bb4d2c273211c0",
	"models/nscale-fast/1080p/sdr.glsl":   "27e4c695d845a3ddc85a4a58cf0ea2801fcfb4a909f2ee595c95a3f2dbf6f691",
	"models/nscale-fast/480p/hdr10.glsl":  "83dad76e84e8bd8e3f638449c287067345b843517b0337ad6313c10f3efcc84d",
	"models/nscale-fast/480p/sdr.glsl":    "7f49864b8e85e956baeebfb79863c82140fa5ea11cf5a968d663d1728d34509e",
	"models/nscale-fast/720p/hdr10.glsl":  "e6589361275f30b381218e6e86349bb1fb9ff1925c58c88ca71bb743c9d7ceee",
	"models/nscale-fast/720p/sdr.glsl":    "43972745bb4fa3a68541bcc2bdc632d5ea9627da67822d26b3f0d1e8a72643ef",
	"models/nscale/1080p/hdr10.glsl":      "f0632fc9d2a5b7f9d9f547f58d215dbcbad288ad696181920fd4189867166d93",
	"models/nscale/1080p/sdr.glsl":        "a3540ae2297d71758694d19f8943451da4c2671bcda74d8459104abb72516a0e",
	"models/nscale/480p/hdr10.glsl":       "438a91fc1b165b1a4b68f006b9480e054cd362c3388a544c5d337271e69ff0e2",
	"models/nscale/480p/sdr.glsl":         "d48aafa5926af3cc10c5473658159085308d18b6f67174fc1e37ef1855b648c1",
	"models/nscale/720p/hdr10.glsl":       "24fb1db799b9f47a65bc5f06ddccfce1c258370196480e069d4c0a7547e9a2fa",
	"models/nscale/720p/sdr.glsl":         "48db72bb7ee5aa98e816047fcf21e12aac31d6e66af7078b216d1e3f160665a9",
}
