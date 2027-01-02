package nscale

import (
	"bufio"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// The published shaders aren't in the repository: MPG_NSCALE_DIR is a folder
// with them (a clone of CB1-NScale, or the extension's nscale folder).
// testdata/hashes.txt is what the project's own nscale_geometry.py (e83e03a)
// gives; MPG_NSCALE_TABLE may name a longer table of the same form.
func TestSameAsTheOriginalTool(t *testing.T) {
	dir := os.Getenv("MPG_NSCALE_DIR")
	if dir == "" {
		t.Skip("set MPG_NSCALE_DIR to the published shaders")
	}
	table := os.Getenv("MPG_NSCALE_TABLE")
	if table == "" {
		table = filepath.Join("testdata", "hashes.txt")
	}
	f, err := os.Open(table)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	n := 0
	for sc := bufio.NewScanner(f); sc.Scan(); {
		var model, signal, want string
		var film, shown Size
		if _, err := fmt.Sscan(sc.Text(), &model, &signal, &film.W, &film.H, &shown.W, &shown.H, &want); err != nil {
			t.Fatal(err)
		}
		p, ok := PlanFor(model, signal, film, shown)
		if !ok {
			t.Errorf("%s: no plan", sc.Text())
			continue
		}
		text, err := p.Shader(dir)
		if err != nil {
			t.Errorf("%s: %v", sc.Text(), err)
			continue
		}
		if sum := sha256.Sum256(text); hex.EncodeToString(sum[:]) != want {
			t.Errorf("%s: another text", sc.Text())
		}
		n++
	}
	t.Logf("%d shaders are the same", n)
}

func TestTier(t *testing.T) {
	for film, want := range map[Size]string{
		{1920, 1080}: "1080p", {1920, 800}: "1080p", {1440, 1080}: "1080p", {3840, 2160}: "1080p",
		{1280, 720}: "720p", {1280, 534}: "720p", {720, 1280}: "720p", {1024, 576}: "480p",
		{854, 480}: "480p", {720, 576}: "480p", {640, 360}: "480p",
	} {
		if got := tierFor(film).name; got != want {
			t.Errorf("%v: %s, want %s", film, got, want)
		}
	}
}

func TestPlanLimits(t *testing.T) {
	for _, c := range []struct {
		model       string
		film, shown Size
		ok          bool
	}{
		{Full, Size{1920, 1080}, uhd, true},
		{Full, Size{3840, 2160}, Size{7680, 4320}, true},
		{Full, Size{4096, 2304}, Size{7680, 4320}, false}, // the buffers
		{Fast, Size{4096, 2304}, Size{7680, 4320}, true},
		{Fast, Size{8192, 4320}, Size{16384, 8640}, true},
		{Fast, Size{9000, 4320}, Size{16384, 8640}, false}, // the texture
		{Full, Size{}, uhd, false},
		{"other", Size{1920, 1080}, uhd, false},
	} {
		if _, ok := PlanFor(c.model, SDR, c.film, c.shown); ok != c.ok {
			t.Errorf("%s %v → %v: %v", c.model, c.film, c.shown, ok)
		}
	}
}

func TestChangedShaderIsRefused(t *testing.T) {
	p, _ := PlanFor(Fast, SDR, Size{1920, 800}, Size{3840, 1600})
	dir := t.TempDir()
	at := filepath.Join(dir, filepath.FromSlash(p.file()))
	if err := os.MkdirAll(filepath.Dir(at), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(at, []byte("//!HOOK LUMA\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := p.Shader(dir); !errors.Is(err, ErrChanged) {
		t.Errorf("err = %v", err)
	}
	// One of another build that slipped through doesn't fit the rules.
	if _, err := p.fit([]byte("//!HOOK LUMA\n")); !errors.Is(err, ErrChanged) {
		t.Errorf("fit: err = %v", err)
	}
}

// The lines a full 720p model is written in, without its network.
const frame = "//!BUFFER CB1_A\n//!STORAGE\n//!VAR uvec2 a[2764800]\n\n//!BUFFER CB1_B\n//!STORAGE\n//!VAR uvec2 b[2764800]\n\n//!BUFFER CB1_X\n//!STORAGE\n//!VAR float xx[3686400]\n\n" +
	"//!HOOK LUMA\n//!WHEN LUMA.w 1280 = LUMA.h 720 = * OUTPUT.w 3840 = * OUTPUT.h 2160 = *\n//!BIND CB1_X\n//!SAVE CB1_DISPATCH\n//!WIDTH 2560\n//!HEIGHT 1440\n" +
	"const ivec2 extent=ivec2(1280,720);\nxx[(p.y*2+0)*2560+p.x*2+0]=(n0);\nxx[(p.y*2+0)*2560+p.x*2+1]=(n1);\nxx[(p.y*2+1)*2560+p.x*2+0]=(n2);\nxx[(p.y*2+1)*2560+p.x*2+1]=(n3);\n\n" +
	"//!HOOK LUMA\n//!WHEN LUMA.w 1280 = LUMA.h 720 = * OUTPUT.w 3840 = * OUTPUT.h 2160 = *\n//!WIDTH OUTPUT.w\n//!HEIGHT OUTPUT.h\n" +
	"float pixel(ivec2 p){ivec2 q=clamp(p,ivec2(0),ivec2(2559,1439));return xx[q.y*2560+q.x];}\nif(any(greaterThanEqual(p,ivec2(3840,2160))))return;\nvec2 c=(vec2(p)+0.5)*vec2(2560.0/3840.0,1440.0/2160.0)-0.5;\n" +
	"imageStore(out_image,p,vec4(clamp(y*(219.0/255.0)+(16.0/255.0),0.0,1.0),0,0,1));\n"

func TestFitWritesTheSizes(t *testing.T) {
	larger, _ := PlanFor(Full, SDR, Size{1280, 534}, Size{3840, 1602})
	text, err := larger.fit([]byte(frame))
	if err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{
		"LUMA.w 1280 = LUMA.h 534 = * OUTPUT.w 3840 = * OUTPUT.h 1602 = *", "a[2050560]", "b[2050560]", "xx[2734080]", "//!HEIGHT 1068",
		"ivec2(2559,1067)", "vec2(2560.0/3840.0,1068.0/1602.0)", "greaterThanEqual(p,ivec2(3840,1602))", "xx[(p.y*2+1)*2560+p.x*2+0]=(n2);",
	} {
		if !bytes.Contains(text, []byte(want)) {
			t.Errorf("no %q in:\n%s", want, text)
		}
	}
	// Smaller than twice the film: the network's picture goes out as it is.
	smaller, _ := PlanFor(Full, SDR, Size{1280, 720}, Size{1600, 900})
	if text, err = smaller.fit([]byte(frame)); err != nil {
		t.Fatal(err)
	}
	if s := string(text); strings.Contains(s, "CB1_X") || strings.Contains(s, "CB1_DISPATCH") || strings.Contains(s, "xx[") || strings.Count(s, "//!HOOK") != 1 ||
		!strings.Contains(s, "imageStore(out_image,p*2+ivec2(1,0),vec4(clamp(((n1))*(219.0/255.0)+(16.0/255.0),0.0,1.0),0,0,1));") {
		t.Errorf("without the last step:\n%s", s)
	}
}

// One text for every size on screen, but where the shader itself goes to it.
func TestSharedText(t *testing.T) {
	film := Size{1280, 720}
	half, _ := PlanFor(Full, SDR, film, Size{1600, 900})
	twice, _ := PlanFor(Full, SDR, film, Size{2560, 1440})
	large, _ := PlanFor(Full, SDR, film, uhd)
	other, _ := PlanFor(Full, SDR, film, Size{3000, 1688})
	hd, _ := PlanFor(Full, HDR, Size{1920, 800}, uhd)
	fast, _ := PlanFor(Fast, SDR, film, uhd)
	if !half.Shared() || !twice.Shared() || half.Name() != twice.Name() || !hd.Shared() || !fast.Shared() {
		t.Error("not shared")
	}
	if large.Shared() || large.Name() == other.Name() || large.Name() == twice.Name() {
		t.Error("shared, though it fits one size")
	}
	dir := os.Getenv("MPG_NSCALE_DIR")
	if dir == "" {
		t.Skip("set MPG_NSCALE_DIR to the published shaders")
	}
	for _, m := range []string{Full, Fast} {
		for _, s := range []string{SDR, HDR} {
			for _, f := range []Size{{1920, 1080}, {1920, 800}, film} {
				texts := map[string]string{}
				for _, shown := range []Size{{2112, 1188}, uhd, {2560, 1440}, {5120, 2880}} {
					p, _ := PlanFor(m, s, f, shown)
					text, err := p.Text(dir)
					if err != nil {
						t.Fatal(err)
					}
					if was, ok := texts[p.Name()]; ok && was != string(text) {
						t.Errorf("%s: two texts", p.Name())
					}
					texts[p.Name()] = string(text)
					if p.Shared() == bytes.Contains(text, []byte("//!WHEN LUMA.w "+fmt.Sprint(f.W)+" = LUMA.h "+fmt.Sprint(f.H)+" = * OUTPUT")) {
						t.Errorf("%s: wrong condition", p.Name())
					}
				}
				if f.W == 1920 && len(texts) != 1 {
					t.Errorf("%s %s %v: %d texts", m, s, f, len(texts))
				}
			}
		}
	}
}
