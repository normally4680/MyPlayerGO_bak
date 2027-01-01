package mpv

import (
	"net/url"
	"regexp"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// Telling a VR film by its name and the shape of its frame, after the words
// DeoVR, HereSphere and SKYBOX read in names.
//
// Most of those words are common ones: "180" is an episode, "OU" a French
// word, "2D" a release. None of them says VR alone. A film is VR when its
// name has a word only VR films have, two of the common ones that belong
// together (_180_LR), or a common one and a frame of that shape.

func vrToken(alts string) *regexp.Regexp {
	return regexp.MustCompile(`(?i)(?:^|[^a-z0-9])(?:` + alts + `)(?:$|[^a-z0-9])`)
}

const (
	vrSbsWords = `f?sbs|hsbs|lr|lrf|3dh|3dsbs|3d[_-]sbs|side[._ -]?by[._ -]?side|half[._ -]?sbs|half[._ -]?side[._ -]?by[._ -]?side|left[._ -]?right|half[._ -]?lr`
	vrTbWords  = `tb|htb|tbf|ou|hou|3dv|over[._ -]?under|top[._ -]?bottom|half[._ -]?ou|half[._ -]?over[._ -]?under|half[._ -]?tb`
	vrRlWords  = `rl|rlf|right[._ -]?left`
	vrBtWords  = `bt|btf|bottom[._ -]?top`
	vrPacks    = `(?:` + vrSbsWords + `|` + vrTbWords + `|` + vrRlWords + `|` + vrBtWords + `)`
	vrShapes   = `(?:180|360|f180|180f|fisheye)`
)

var (
	// Words only VR films have.
	reVrLens    = vrToken(`(mkx200|mkx22|vrca220|fisheye[._ -]?190|fisheye[._ -]?200|vr200|rf52)`)
	reVrEac360  = vrToken(`eac[._ -]?360|360[._ -]?eac`)
	reVr180Sure = vrToken(`vr[._ -]?180|180[._ -]?vr|180x180|half[._ -]?equirect(?:angular)?`)
	reVr360Sure = vrToken(`vr[._ -]?360|360[._ -]?vr|360x180|equirect(?:angular)?`)
	reVrTag     = regexp.MustCompile(`(?i)【vr】|\[vr\]|\(vr\)`)
	// The usual pair of two common words.
	reVrPair = vrToken(vrShapes + `[._ -]{0,3}` + vrPacks + `|` + vrPacks + `[._ -]{0,3}` + vrShapes)

	// Common words, which need a second sign.
	reVrWord    = vrToken(`vr`)
	reVrEac     = vrToken(`eac(?:[._ -]?360)?|360[._ -]?eac`)
	reVrFisheye = vrToken(`dual[._ -]?fisheye|fisheye|f180|180f`)
	reVrCyl     = vrToken(`cylindrical|cylinder`)
	reVr180     = regexp.MustCompile(`(?i)(?:^|[^a-z0-9第])180(?:$|[^a-z0-9集话話回期])`)
	reVr360     = regexp.MustCompile(`(?i)(?:^|[^a-z0-9第])360(?:$|[^a-z0-9集话話回期])`)
	reVrPair180 = vrToken(`180[._ -]{0,3}` + vrPacks + `|` + vrPacks + `[._ -]{0,3}180`)
	reVrPair360 = vrToken(`360[._ -]{0,3}` + vrPacks + `|` + vrPacks + `[._ -]{0,3}360`)

	// How the two eyes are packed. A number may stand right before the word
	// (180LR).
	reVrRL   = vrToken(`(?:180|360)?(?:` + vrRlWords + `)`)
	reVrBT   = vrToken(`(?:180|360)?(?:` + vrBtWords + `)`)
	reVrSBS  = vrToken(`(?:180|360)?(?:` + vrSbsWords + `)`)
	reVrTB   = vrToken(`(?:180|360)?(?:` + vrTbWords + `)`)
	reVrMono = vrToken(`2d|mono`)
	reVr3D   = vrToken(`3d`)
)

func fisheyeFovForToken(tok string) float64 {
	tok = strings.ToLower(strings.NewReplacer(".", "", "_", "", " ", "", "-", "").Replace(tok))
	switch tok {
	case "vrca220", "mkx22":
		return 220
	case "mkx200", "vr200", "fisheye200":
		return 200
	case "fisheye190", "rf52":
		return 190
	}
	return VrDefaultFisheyeFovDeg
}

// vrFrame is the shape of a frame, as far as it can say something of VR.
type vrFrame int

const (
	frameOther  vrFrame = iota
	frame2to1           // one sphere, or two half ones side by side; many films too
	frame4to1           // two spheres side by side
	frameSquare         // two spheres on top of each other, or one half one
	frame1to2           // the same, squeezed; every upright phone clip too
)

func vrFrameOf(w, h int) vrFrame {
	if w <= 0 || h <= 0 {
		return frameOther
	}
	near := func(want, tol float64) bool {
		d := float64(w)/float64(h) - want
		return d < tol && d > -tol
	}
	switch {
	case near(2, 0.05):
		return frame2to1
	case near(4, 0.08):
		return frame4to1
	case near(1, 0.05) && w >= 1920: // smaller ones are clips for a phone
		return frameSquare
	case near(0.5, 0.03):
		return frame1to2
	}
	return frameOther
}

// vrPathParts are the file's name and its folders. What only says where the
// file is (server, port, drive, query, a media server's stream address) is
// left out.
func vrPathParts(p string) (name string, dirs []string) {
	if p == "" || store.IsMediaStream(p) {
		return "", nil
	}
	if scheme, rest, ok := strings.Cut(p, "://"); ok {
		switch strings.ToLower(scheme) {
		case "edl", "bd", "memory":
			return "", nil
		case "http", "https":
			if i := strings.IndexAny(rest, "?#"); i >= 0 {
				rest = rest[:i]
			}
			if u, err := url.PathUnescape(rest); err == nil {
				rest = u
			}
		}
		_, p, _ = strings.Cut(rest, "/")
	} else {
		p = strings.ReplaceAll(p, `\`, "/")
		if unc, ok := strings.CutPrefix(p, "//"); ok {
			_, p, _ = strings.Cut(unc, "/")
		}
	}
	if len(p) >= 2 && p[1] == ':' {
		p = p[2:]
	}
	parts := strings.FieldsFunc(p, func(r rune) bool { return r == '/' })
	if len(parts) == 0 {
		return "", nil
	}
	return parts[len(parts)-1], parts[:len(parts)-1]
}

func matchCustomVrKeyword(text string, keywords []string) bool {
	lower := strings.ToLower(text)
	for _, raw := range keywords {
		kw := strings.TrimSpace(raw)
		if len(kw) >= 3 && strings.EqualFold(kw[:3], "re:") {
			if pat := strings.TrimSpace(kw[3:]); pat != "" {
				if re, err := regexp.Compile("(?i)" + pat); err == nil && re.MatchString(text) {
					return true
				}
			}
			continue
		}
		if kw != "" && strings.Contains(lower, strings.ToLower(kw)) {
			return true
		}
	}
	return false
}

// vrGeometryOf reads the projection a text names ("" none).
func vrGeometryOf(text string, folders bool) (geom string, lens float64) {
	if m := reVrLens.FindStringSubmatch(text); m != nil {
		return "fisheye", fisheyeFovForToken(m[1])
	}
	has := func(sure, common *regexp.Regexp) bool {
		return sure.MatchString(text) || !folders && common != nil && common.MatchString(text)
	}
	switch {
	case has(reVrEac360, reVrEac):
		return "eac", 0
	case !folders && reVrFisheye.MatchString(text):
		return "fisheye", 0
	case !folders && reVrCyl.MatchString(text):
		return "cylindrical", 0
	case has(reVr180Sure, reVr180), !folders && reVrPair180.MatchString(text):
		return "180", 0
	case has(reVr360Sure, reVr360), !folders && reVrPair360.MatchString(text):
		return "360", 0
	}
	return "", 0
}

// vrStereoOf reads how the eyes are packed ("" not said; swapped: the right
// eye comes first).
func vrStereoOf(text string) (stereo string, swapped bool) {
	switch {
	case reVrRL.MatchString(text):
		return "sbs", true
	case reVrBT.MatchString(text):
		return "tb", true
	case reVrSBS.MatchString(text):
		return "sbs", false
	case reVrTB.MatchString(text):
		return "tb", false
	case reVrMono.MatchString(text):
		return "mono", false
	}
	return "", false
}

// DetectVrFormat returns the VR mode of a film (not enabled: a plain one)
// from its title, address and frame. auto2to1 takes every large 2:1 film
// that says nothing for VR180.
func DetectVrFormat(w, h int, title, displayPath, rawPath string, customKeywords []string, auto2to1 bool, defaultFov float64) VrMode {
	base := DefaultVrMode(defaultFov)
	frame := vrFrameOf(w, h)
	if strings.Contains(title, "://") { // an address opened as it is
		title, _ = vrPathParts(title)
	}
	names, dirs := []string{title}, []string{}
	for i, p := range []string{displayPath, rawPath} {
		if i == 1 && p == displayPath {
			continue
		}
		n, d := vrPathParts(p)
		names, dirs = append(names, n), append(dirs, d...)
	}
	// A line each: words of two of them never make a pair.
	name, dir := strings.Join(names, "\n"), strings.Join(dirs, "\n")

	geom, lens := vrGeometryOf(name, false)
	named := geom != ""
	stereo, swapped := vrStereoOf(name)
	packed := stereo == "sbs" || stereo == "tb"

	sure := func(s string) bool {
		return reVrLens.MatchString(s) || reVrEac360.MatchString(s) || reVr180Sure.MatchString(s) || reVr360Sure.MatchString(s) || reVrTag.MatchString(s)
	}
	inName := sure(name) || reVrPair.MatchString(name) || matchCustomVrKeyword(name+"\n"+strings.Join(dirs, "/"), customKeywords)
	word := reVrWord.MatchString(name)
	inDir := sure(dir) || reVrWord.MatchString(dir)
	vrShape := frame == frame2to1 || frame == frame4to1 || frame == frameSquare

	source := "filename"
	switch {
	case inName:
	case (word || inDir) && (named || vrShape || word && frame == frame1to2):
	case (geom == "180" || geom == "360" || geom == "fisheye") && vrShape:
	case stereo == "sbs" && frame == frame2to1 && w >= 5000, // larger than any 3D film
		stereo == "tb" && frame == frameSquare:
	case frame == frame4to1:
		source = "shape"
	case auto2to1 && w >= 3840 && frame == frame2to1:
		source = "shape"
		geom, stereo, swapped = "180", "sbs", false
	default:
		return base
	}

	if geom == "" {
		geom, lens = vrGeometryOf(dir, true)
	}
	if !packed && stereo == "" {
		stereo, swapped = vrStereoOf(dir)
	}
	if geom == "" {
		switch {
		case frame == frame4to1, frame == frame1to2, stereo == "tb", stereo == "mono" && frame != frameSquare:
			geom = "360"
		default:
			geom = "180"
			if stereo == "" && frame != frameSquare {
				stereo = "sbs"
			}
		}
	}
	if stereo == "" {
		stereo = "mono"
		switch {
		case lens > 0,
			geom != "360" && frame == frame2to1,
			geom != "360" && reVr3D.MatchString(name),
			geom == "360" && frame == frame4to1:
			stereo = "sbs"
		case geom == "360" && (frame == frameSquare || frame == frame1to2):
			stereo = "tb"
		}
	}

	m := base
	m.Enabled, m.Detected, m.Source = true, true, source
	m.Geometry, m.Stereo = geom, stereo
	if lens > 0 {
		m.FisheyeFov = lens
	}
	if swapped && stereo != "mono" {
		m.Eye = "right"
	}
	return m.Normalized(defaultFov)
}
