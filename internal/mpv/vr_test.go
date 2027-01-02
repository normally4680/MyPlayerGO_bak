package mpv

import (
	"encoding/json"
	"fmt"
	"math"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/shaders"
)

func TestDetectVrFormat(t *testing.T) {
	cases := []struct {
		name     string
		w, h     int
		title    string
		path     string
		keywords []string
		auto2to1 bool
		wantOn   bool
		wantGeom string
		wantSt   string
		wantEye  string
		wantFish float64
	}{
		{
			name: "plain 16:9 movie stays 2D",
			w:    3840, h: 2160,
			title:    "Interstellar.2014.2160p.mkv",
			wantOn:   false,
			wantGeom: "flat",
		},
		{
			name: "untagged 2:1 Univisium cinema stays 2D by default",
			w:    3840, h: 1920,
			title:    "Stranger Things S04E01.mkv",
			wantOn:   false,
			wantGeom: "flat",
		},
		{
			name: "untagged 2:1 high-res triggers VR180 when auto2to1 enabled",
			w:    7680, h: 3840,
			title:    "sample.mp4",
			auto2to1: true,
			wantOn:   true,
			wantGeom: "180",
			wantSt:   "sbs",
			wantEye:  "left",
		},
		{
			name: "VR180 SBS tag",
			w:    7680, h: 3840,
			title:    "Demo_180_LR.mp4",
			wantOn:   true,
			wantGeom: "180",
			wantSt:   "sbs",
			wantEye:  "left",
		},
		{
			name: "right-left swaps default eye to right",
			w:    7680, h: 3840,
			title:    "Demo_180_RL.mp4",
			wantOn:   true,
			wantGeom: "180",
			wantSt:   "sbs",
			wantEye:  "right",
		},
		{
			name: "MKX200 fisheye detects 200 degree lens",
			w:    7680, h: 3840,
			title:    "Clip_MKX200.mp4",
			wantOn:   true,
			wantGeom: "fisheye",
			wantSt:   "sbs",
			wantEye:  "left",
			wantFish: 200,
		},
		{
			name: "360 top-bottom",
			w:    4096, h: 4096,
			title:    "SpaceWalk_360_TB.mp4",
			wantOn:   true,
			wantGeom: "360",
			wantSt:   "tb",
			wantEye:  "left",
		},
		{
			name: "unambiguous 4:1 shape detects 360 SBS",
			w:    7680, h: 1920,
			title:    "plain_name.mp4",
			wantOn:   true,
			wantGeom: "360",
			wantSt:   "sbs",
			wantEye:  "left",
		},
		{
			name: "VR folder path triggers VR180 SBS",
			w:    5760, h: 2880,
			title:    "Episode 1",
			path:     "smb://nas/videos/VR/clip.mp4",
			wantOn:   true,
			wantGeom: "180",
			wantSt:   "sbs",
			wantEye:  "left",
		},
		{
			name: "custom regex keyword matches",
			w:    5760, h: 2880,
			title:    "DEMO-VR-001",
			keywords: []string{"re:demo-vr-\\d+"},
			wantOn:   true,
			wantGeom: "180",
			wantSt:   "sbs",
			wantEye:  "left",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := DetectVrFormat(tc.w, tc.h, tc.title, tc.path, "", tc.keywords, tc.auto2to1, 100)
			if got.Enabled != tc.wantOn {
				t.Fatalf("Enabled=%v, want %v (%+v)", got.Enabled, tc.wantOn, got)
			}
			if got.Geometry != tc.wantGeom {
				t.Fatalf("Geometry=%q, want %q", got.Geometry, tc.wantGeom)
			}
			if tc.wantSt != "" && got.Stereo != tc.wantSt {
				t.Fatalf("Stereo=%q, want %q", got.Stereo, tc.wantSt)
			}
			if tc.wantEye != "" && got.Eye != tc.wantEye {
				t.Fatalf("Eye=%q, want %q", got.Eye, tc.wantEye)
			}
			if tc.wantFish > 0 && math.Abs(got.FisheyeFov-tc.wantFish) > 0.1 {
				t.Fatalf("FisheyeFov=%v, want %v", got.FisheyeFov, tc.wantFish)
			}
		})
	}
}

func TestVrModeNormalizedUnsupportedPair(t *testing.T) {
	// 180 + TB is not a supported packing; should normalize to 180 + SBS.
	m := VrMode{Enabled: true, Geometry: "180", Stereo: "tb", Eye: "right", Fov: 300}.Normalized(100)
	if !m.Enabled || m.Geometry != "180" || m.Stereo != "sbs" || m.Eye != "right" || m.Fov != VrMaxFovDeg {
		t.Fatalf("unexpected normalized mode: %+v", m)
	}
}

func TestVrCamDeltaOpt(t *testing.T) {
	got := vrCamDeltaOpt(VrMode{Fov: 90}, VrCamera{Yaw: 0.5, Pitch: -0.25, Roll: 0, Fov: 0})
	want := "vrFov=1.57080,vrYaw=0.50000,vrPitch=-0.25000,vrRoll=0.00000"
	if got != want {
		t.Fatalf("vrCamDeltaOpt = %q, want %q", got, want)
	}
}

func TestClampVrCamera180Limit(t *testing.T) {
	m180 := VrMode{Enabled: true, Geometry: "180", Stereo: "sbs", Fov: 100}
	clamped := clampVrCamera(VrCamera{Yaw: 2.4, Pitch: 0.2}, m180, 100, true)
	if math.Abs(clamped.Yaw-math.Pi/2) > 1e-6 {
		t.Fatalf("180° clamped yaw = %v, want pi/2", clamped.Yaw)
	}
	unclamped := clampVrCamera(VrCamera{Yaw: 2.4, Pitch: 0.2}, m180, 100, false)
	if math.Abs(unclamped.Yaw-2.4) > 1e-6 {
		t.Fatalf("180° unclamped yaw = %v, want 2.4", unclamped.Yaw)
	}

	mkx200 := VrMode{Enabled: true, Geometry: "fisheye", Stereo: "sbs", FisheyeFov: 200, Fov: 100}
	fish := clampVrCamera(VrCamera{Yaw: -2.5}, mkx200, 100, true)
	wantFish := -100.0 * math.Pi / 180.0
	if math.Abs(fish.Yaw-wantFish) > 1e-6 {
		t.Fatalf("MKX200 clamped yaw = %v, want %v", fish.Yaw, wantFish)
	}

	m360 := VrMode{Enabled: true, Geometry: "360", Stereo: "mono", Fov: 100}
	free := clampVrCamera(VrCamera{Yaw: 2.8}, m360, 100, true)
	if math.Abs(free.Yaw-2.8) > 1e-6 {
		t.Fatalf("360° yaw should not clamp: got %v", free.Yaw)
	}
}

func TestVrModeNormalizedRoll(t *testing.T) {
	m := VrMode{Enabled: true, Geometry: "180", Stereo: "sbs", Roll: 90}.Normalized(100)
	if m.Roll != VrMaxRollDeg {
		t.Fatalf("Roll = %v, want %v", m.Roll, VrMaxRollDeg)
	}
}

// Delay detection across the same path reopening as well as a manual
// switch to flat. Neither case can be detected by comparing filenames.
func TestVrStaleDetection(t *testing.T) {
	for _, manual := range []bool{false, true} {
		c := &Controller{source: PlayRequest{Path: "video.mp4"}}
		c.vr.w, c.vr.h = 1920, 960
		c.OnVrDetect = func(req PlayRequest, w, h int) (*VrMode, bool) {
			if req.Path != "video.mp4" {
				t.Fatalf("detected %q", req.Path)
			}
			if manual {
				if err := c.SetVrMode(DefaultVrMode(100)); err != nil {
					t.Fatal(err)
				}
			} else {
				c.mu.Lock()
				c.resetVrForNewFileLocked()
				c.mu.Unlock()
			}
			return &VrMode{Enabled: true, Geometry: "360"}, true
		}
		if err := c.detectVr(0); err != nil {
			t.Fatal(err)
		}
		if c.VrEnabled() || c.vr.epoch != 1 {
			t.Fatalf("stale detection applied (manual=%v)", manual)
		}
		if err := c.detectVr(0); err != nil || c.vr.epoch != 1 {
			t.Fatalf("stale event: %v", err)
		}
	}
}

func TestVrCameraCoalescingAndReset(t *testing.T) {
	client, server := net.Pipe()
	defer server.Close()
	defer client.Close()
	commands := make(chan string, 4)
	release := make(chan struct{})
	done := make(chan struct{})
	defer close(done)
	go func() {
		dec, enc := json.NewDecoder(server), json.NewEncoder(server)
		first := true
		for {
			var req struct {
				ID      int64    `json:"request_id"`
				Command []string `json:"command"`
			}
			if dec.Decode(&req) != nil {
				return
			}
			if req.Command[0] != "disable_event" {
				select {
				case commands <- strings.Join(req.Command, " "):
				case <-done:
					return
				}
				if first {
					first = false
					select {
					case <-release:
					case <-done:
						return
					}
				}
			}
			if enc.Encode(map[string]any{"request_id": req.ID, "error": "success"}) != nil {
				return
			}
		}
	}()
	expect := func(part string) {
		t.Helper()
		select {
		case cmd := <-commands:
			if !strings.Contains(cmd, part) {
				t.Fatalf("want %s, got %s", part, cmd)
			}
		case <-time.After(2 * time.Second):
			t.Fatalf("missing %s", part)
		}
	}
	c := &Controller{cmdc: newCmdConn(client), vr: vrState{mode: VrMode{Enabled: true, Geometry: "360", Fov: 100}}}
	move := func(epoch uint64, yaw float64) {
		t.Helper()
		if err := c.SetVrCamera(VrCamera{Epoch: epoch, Yaw: yaw, Fov: 100}); err != nil {
			t.Fatal(err)
		}
	}
	move(0, 0.2)
	expect("vrYaw=0.20000")
	for i := 1; i <= 100; i++ {
		move(0, float64(i)/100)
	}
	close(release)
	expect("vrYaw=1.00000")
	if err := c.ResetVrCamera(); err != nil {
		t.Fatal(err)
	}
	expect("vrYaw=0.00000")
	move(0, 1.5)
	if cam := c.VrCamera(); cam.Yaw != 0 || cam.Epoch != 1 || cam.Epoch != c.Snapshot().VrEpoch {
		t.Fatalf("reset lost: %+v", cam)
	}
	move(1, 0.01)
	expect("vrYaw=0.01000")
}

// putVrExt puts the extension's files where a controller without a store
// looks for them.
func putVrExt(t *testing.T, root string, abi int) string {
	t.Helper()
	dir := VrDir(filepath.Join(root, "data"))
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	for n, b := range map[string]string{shaders.VrFile: shaders.VrProjectionGLSL(), shaders.VrStamp: fmt.Sprintf(`{"abi":%d}`, abi)} {
		if err := os.WriteFile(filepath.Join(dir, n), []byte(b), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return dir
}

// The projection comes from the extension: without it, or with one of another
// ABI, a film stays flat and plays on; with it VR goes on and off again.
func TestVrShaderFromExtension(t *testing.T) {
	root := t.TempDir()
	paths, err := shaders.EnsureRuntimeAssets(root)
	if err != nil {
		t.Fatal(err)
	}
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	go func() {
		dec, enc := json.NewDecoder(server), json.NewEncoder(server)
		var req struct {
			ID int64 `json:"request_id"`
		}
		for dec.Decode(&req) == nil {
			if enc.Encode(map[string]any{"request_id": req.ID, "error": "success"}) != nil {
				return
			}
		}
	}()
	c := &Controller{cmdc: newCmdConn(client), shaderPaths: paths, portableRoot: root}
	on := VrMode{Enabled: true, Geometry: "360"}
	refused := func(what string) {
		t.Helper()
		if err := c.SetVrMode(on); err == nil || c.VrEnabled() || strings.Contains(c.shaderList, shaders.VrFile) {
			t.Fatalf("%s: %v, on %v, %s", what, err, c.VrEnabled(), c.shaderList)
		}
	}
	refused("no extension")
	dir := putVrExt(t, root, shaders.VrABI+1)
	if s := VrExtState(dir); s != "outdated" {
		t.Fatalf("another ABI: %q", s)
	}
	refused("another ABI")
	putVrExt(t, root, shaders.VrABI)
	if err := c.SetVrMode(on); err != nil || !c.VrEnabled() || !strings.Contains(c.shaderList, filepath.Join(dir, shaders.VrFile)) {
		t.Fatalf("%v, %s", err, c.shaderList)
	}
	if err := c.SetVrMode(DefaultVrMode(100)); err != nil || strings.Contains(c.shaderList, shaders.VrFile) {
		t.Fatalf("off: %v, %s", err, c.shaderList)
	}
}

func TestVrActivationFailure(t *testing.T) {
	c := &Controller{cmdc: &cmdConn{turn: make(chan struct{}, 1)}, aspectMode: "fit"}
	c.portableRoot = t.TempDir()
	putVrExt(t, c.portableRoot, shaders.VrABI)
	if err := c.SetVrMode(VrMode{Enabled: true, Geometry: "360"}); err == nil {
		t.Fatal("expected IPC failure")
	}
	if s := c.Snapshot(); s.Vr.Enabled || s.Notice == nil || s.AspectMode != "fit" {
		t.Fatalf("failed rollback: %+v, notice %v", s.Vr, s.Notice)
	}
}

func TestVrSwitchToFlatRestoresAspectAndShaders(t *testing.T) {
	root := t.TempDir()
	paths, err := shaders.EnsureRuntimeAssets(root)
	if err != nil {
		t.Fatal(err)
	}
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()

	var recMu sync.Mutex
	var cmds []string
	go func() {
		dec, enc := json.NewDecoder(server), json.NewEncoder(server)
		for {
			var req struct {
				ID      int64 `json:"request_id"`
				Command []any `json:"command"`
			}
			if dec.Decode(&req) != nil {
				return
			}
			if len(req.Command) > 0 && req.Command[0] != "disable_event" {
				if raw, err := json.Marshal(req.Command); err == nil {
					recMu.Lock()
					cmds = append(cmds, string(raw))
					recMu.Unlock()
				}
			}
			if enc.Encode(map[string]any{"request_id": req.ID, "error": "success"}) != nil {
				return
			}
		}
	}()
	takeCmds := func() []string {
		recMu.Lock()
		defer recMu.Unlock()
		out := append([]string(nil), cmds...)
		cmds = nil
		return out
	}

	c := &Controller{cmdc: newCmdConn(client), shaderPaths: paths, portableRoot: root, aspectMode: "16:9"}
	putVrExt(t, root, shaders.VrABI)
	if err := c.SetVrMode(VrMode{Enabled: true, Geometry: "180", Stereo: "sbs"}); err != nil {
		t.Fatal(err)
	}
	enableCmds := strings.Join(takeCmds(), "\n")
	if !strings.Contains(enableCmds, "vr-projection.glsl") || !strings.Contains(enableCmds, `"keepaspect","no"`) {
		t.Fatalf("VR enable missing shader or keepaspect=no:\n%s", enableCmds)
	}

	// Changing aspect while VR is active updates saved mode without breaking rectilinear VR output.
	if err := c.SetAspect("fill"); err != nil {
		t.Fatal(err)
	}
	if got := c.Snapshot().AspectMode; got != "fill" {
		t.Fatalf("AspectMode = %q, want fill", got)
	}
	if extra := takeCmds(); len(extra) != 0 {
		t.Fatalf("SetAspect while VR active sent unexpected IPC: %v", extra)
	}

	// Switching from a VR video to a plain 2D video resets VR, removes the VR shader,
	// and restores the deferred "fill" aspect mode.
	finishVrLoad := c.vrBeginLoad()
	c.mu.Lock()
	c.source = PlayRequest{Path: "plain-movie.mkv"}
	wasVr, aspect := c.resetVrForNewFileLocked(), c.aspectMode
	c.mu.Unlock()
	finishVrLoad(wasVr, aspect)

	if !wasVr || aspect != "fill" {
		t.Fatalf("got wasVr=%v aspect=%q, want true fill", wasVr, aspect)
	}
	if s := c.Snapshot(); s.Vr.Enabled || s.Vr.Geometry != "flat" {
		t.Fatalf("VR not reset after switch to flat: %+v", s.Vr)
	}
	resetCmds := takeCmds()
	var sawShaderWithoutVr, sawKeepAspect, sawPanscan bool
	for _, cmd := range resetCmds {
		if strings.Contains(cmd, `"glsl-shaders"`) && !strings.Contains(cmd, "vr-projection.glsl") {
			sawShaderWithoutVr = true
		}
		if strings.Contains(cmd, `"keepaspect","yes"`) {
			sawKeepAspect = true
		}
		if strings.Contains(cmd, `"panscan",1`) {
			sawPanscan = true
		}
	}
	if !sawShaderWithoutVr || !sawKeepAspect || !sawPanscan {
		t.Fatalf("switch to flat did not restore shaders/aspect:\n%s", strings.Join(resetCmds, "\n"))
	}

	// A consecutive plain-to-plain switch must not emit redundant VR cleanup IPC.
	finishVrLoad = c.vrBeginLoad()
	c.mu.Lock()
	c.source = PlayRequest{Path: "plain-movie-2.mkv"}
	wasVr, aspect = c.resetVrForNewFileLocked(), c.aspectMode
	c.mu.Unlock()
	finishVrLoad(wasVr, aspect)
	if wasVr {
		t.Fatal("expected wasVr=false on second flat switch")
	}
	if extra := takeCmds(); len(extra) != 0 {
		t.Fatalf("plain-to-plain switch emitted unexpected IPC: %v", extra)
	}
}

func TestVrConcurrentManualToggleDuringLoadReset(t *testing.T) {
	root := t.TempDir()
	paths, err := shaders.EnsureRuntimeAssets(root)
	if err != nil {
		t.Fatal(err)
	}
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	go func() {
		dec, enc := json.NewDecoder(server), json.NewEncoder(server)
		var req struct {
			ID int64 `json:"request_id"`
		}
		for dec.Decode(&req) == nil {
			if enc.Encode(map[string]any{"request_id": req.ID, "error": "success"}) != nil {
				return
			}
		}
	}()

	c := &Controller{cmdc: newCmdConn(client), shaderPaths: paths, portableRoot: root, aspectMode: "fit"}
	putVrExt(t, root, shaders.VrABI)
	if err := c.SetVrMode(VrMode{Enabled: true, Geometry: "180", Stereo: "sbs"}); err != nil {
		t.Fatal(err)
	}

	// Hold vrBeginLoad across the source swap; a concurrent manual SetVrMode must wait
	// until finishVrLoad completes rather than interleaving between reset and cleanup.
	finishVrLoad := c.vrBeginLoad()
	toggleDone := make(chan error, 1)
	go func() {
		toggleDone <- c.SetVrMode(VrMode{Enabled: true, Geometry: "360", Stereo: "mono"})
	}()
	select {
	case err := <-toggleDone:
		t.Fatalf("SetVrMode bypassed vrBeginLoad lock (err=%v)", err)
	case <-time.After(40 * time.Millisecond):
	}

	c.mu.Lock()
	c.source = PlayRequest{Path: "next.mkv"}
	wasVr, aspect := c.resetVrForNewFileLocked(), c.aspectMode
	c.mu.Unlock()
	finishVrLoad(wasVr, aspect)

	select {
	case err := <-toggleDone:
		if err != nil {
			t.Fatalf("manual SetVrMode after load failed: %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("manual SetVrMode deadlocked after finishVrLoad")
	}
	if s, cam := c.Snapshot(), c.VrCamera(); !s.Vr.Enabled || s.Vr.Geometry != "360" || s.VrEpoch != cam.Epoch {
		t.Fatalf("inconsistent state after serialized manual toggle: snap=%+v cam=%+v", s.Vr, cam)
	}

	// Stress concurrent file-load resets, manual toggles, camera pushes, and snapshots.
	var wg sync.WaitGroup
	wg.Add(3)
	go func() {
		defer wg.Done()
		for i := 0; i < 15; i++ {
			finish := c.vrBeginLoad()
			c.mu.Lock()
			c.source = PlayRequest{Path: "stress.mkv"}
			was, asp := c.resetVrForNewFileLocked(), c.aspectMode
			c.mu.Unlock()
			finish(was, asp)
		}
	}()
	go func() {
		defer wg.Done()
		for i := 0; i < 15; i++ {
			if i%2 == 0 {
				_ = c.SetVrMode(VrMode{Enabled: true, Geometry: "180", Stereo: "sbs"})
			} else {
				_ = c.SetVrMode(DefaultVrMode(100))
			}
		}
	}()
	go func() {
		defer wg.Done()
		for i := 0; i < 30; i++ {
			snap := c.Snapshot()
			_ = c.SetVrCamera(VrCamera{Epoch: snap.VrEpoch, Yaw: 0.1, Pitch: 0.05, Fov: 95})
			_ = c.ResetVrCamera()
		}
	}()
	wg.Wait()

	if err := c.SetVrMode(DefaultVrMode(100)); err != nil {
		t.Fatal(err)
	}
	if c.VrEnabled() {
		t.Fatal("expected VR disabled after settling")
	}
}
