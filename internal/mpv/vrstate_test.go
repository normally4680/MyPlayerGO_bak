package mpv

import (
	"encoding/json"
	"fmt"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// The size of the last file arrives while the next one loads, and the next
// one's before loadfile's answer.
func TestVrSizeOfTheRightFile(t *testing.T) {
	asked := make(chan string, 8)
	c := &Controller{}
	c.OnVrDetect = func(req PlayRequest, w, h int) (*VrMode, bool) {
		asked <- fmt.Sprintf("%s %dx%d", req.Path, w, h)
		return nil, true
	}
	want := func(s string) {
		t.Helper()
		select {
		case got := <-asked:
			if s == "" || got != s {
				t.Fatalf("got %q, want %q", got, s)
			}
		case <-time.After(150 * time.Millisecond):
			if s != "" {
				t.Fatalf("not asked, want %q", s)
			}
		}
	}
	load := func(path string) {
		c.mu.Lock()
		c.source = PlayRequest{Path: path}
		c.vpKey = ""
		c.resetVrForNewFileLocked()
		c.vr.loading = true
		c.mu.Unlock()
	}
	start := func(id int64) { c.onEvent(ipcLine{Event: "start-file", EntryID: id}) }
	size := func(w, h int) {
		c.onEvent(ipcLine{Event: "property-change", Name: "video-params", Data: json.RawMessage(fmt.Sprintf(`{"w":%d,"h":%d}`, w, h))})
	}
	answer := func(id int) { c.vrFileLoaded(json.RawMessage(fmt.Sprintf(`{"playlist_entry_id":%d}`, id))) }

	// mpv's first file: no loadfile.
	c.source = PlayRequest{Path: "a"}
	start(1)
	size(100, 50)
	want("a 100x50")

	load("b")
	size(100, 60) // still a's
	want("")
	answer(2)
	want("")
	start(2)
	size(300, 150)
	want("b 300x150")

	// The answer last.
	load("c")
	start(3)
	size(400, 200)
	want("")
	answer(3)
	want("c 400x200")

	// Two in a row: d starts when e is already wanted.
	load("d")
	load("e")
	start(4)
	size(500, 250)
	answer(5)
	want("")
	start(5)
	size(600, 300)
	want("e 600x300")

	// The same size as before says nothing new; the first frame tells.
	load("f")
	start(6)
	answer(6)
	want("")
	c.onEvent(ipcLine{Event: "playback-restart"})
	want("f 600x300")
	c.onEvent(ipcLine{Event: "playback-restart"}) // a seek
	want("")

	// The player closed and opened again: a new mpv, whose start-file came
	// before the app was connected to it.
	c.mu.Lock()
	c.source = PlayRequest{Path: "g"}
	c.vpKey = ""
	c.vrLaunchedLocked()
	c.mu.Unlock()
	size(700, 350)
	want("g 700x350")
}

// Only gpu-next runs the projection; what isn't known isn't refused.
func TestVrRenderer(t *testing.T) {
	for vo, want := range map[string]bool{`"gpu-next"`: true, `"libmpv"`: true, `null`: true, `"gpu"`: false, `"x11"`: false, `"wlshm"`: false} {
		if vrRenderer(json.RawMessage(vo)) != want {
			t.Errorf("%s: %v", vo, !want)
		}
	}
}

// Switched off, a film keeps what it was; forgotten or another one, it doesn't.
func TestVrKeepsItsShape(t *testing.T) {
	c := &Controller{}
	was := VrShape{"360", "tb", "right"}
	_ = c.SetVrMode(VrMode{Enabled: true, Geometry: "360", Stereo: "tb", Eye: "right"})
	for range 2 { // off, and off once more
		_ = c.SetVrMode(DefaultVrMode(100))
		if m := c.VrState(); m.Enabled || m.Last != was {
			t.Fatalf("%+v", m)
		}
	}
	_ = c.SetVrMode(VrMode{Enabled: true, Geometry: "180", Stereo: "sbs"})
	if m := c.VrState(); m.Last != (VrShape{"180", "sbs", "left"}) {
		t.Fatalf("%+v", m)
	}
	if _ = c.ForgetVr(); c.VrState().Last != (VrShape{}) {
		t.Fatal("not forgotten")
	}
	_ = c.SetVrMode(VrMode{Enabled: true, Geometry: "360"})
	c.mu.Lock()
	c.resetVrForNewFileLocked()
	c.mu.Unlock()
	if c.VrState().Last != (VrShape{}) {
		t.Fatal("the next film has the last one's")
	}
}

// Switched off, nothing is settled: the film is looked at once it is on.
func TestVrDetectsOnceSwitchedOn(t *testing.T) {
	on := false
	c := &Controller{source: PlayRequest{Path: "a"}}
	c.vr.w, c.vr.h = 200, 100
	c.OnVrDetect = func(PlayRequest, int, int) (*VrMode, bool) {
		return &VrMode{Enabled: true, Geometry: "360"}, on
	}
	if _ = c.DetectVr(); c.VrEnabled() || c.vr.epoch != 0 {
		t.Fatal("VR while switched off")
	}
	on = true
	if _ = c.DetectVr(); !c.VrEnabled() {
		t.Fatal("not detected once switched on")
	}
	// Shown flat it is still a VR film, and it isn't asked about again.
	_ = c.SetVrMode(DefaultVrMode(100))
	if _ = c.DetectVr(); c.VrEnabled() || !c.VrState().Detected {
		t.Fatalf("%+v", c.VrState())
	}
	_ = c.ForgetVr()
	if c.VrState().Detected {
		t.Fatal("not forgotten")
	}
	epoch := c.vr.epoch
	if _ = c.ForgetVr(); c.vr.epoch != epoch {
		t.Fatal("a plain film is left alone")
	}
	c.resetVrForNewFileLocked()
	if c.VrState().Detected {
		t.Fatal("the next file starts plain")
	}
}

// A store busy saving holds up no mouse move.
func TestVrCameraNeedsNoStore(t *testing.T) {
	st := store.NewManager(t.TempDir())
	c := &Controller{store: st, cmdc: &cmdConn{turn: make(chan struct{}, 1)}}
	c.SetVrPrefs(80, false)
	c.vr.mode = VrMode{Enabled: true, Geometry: "180", Fov: 80}
	saving, release, saved := make(chan struct{}), make(chan struct{}), make(chan struct{})
	go func() {
		_ = st.Update(func(*store.State) { close(saving); <-release })
		close(saved)
	}()
	<-saving
	moved := make(chan struct{})
	go func() {
		_ = c.SetVrCamera(VrCamera{Yaw: 3})
		close(moved)
	}()
	select {
	case <-moved:
	case <-time.After(3 * time.Second):
		t.Error("the camera waits for the store")
	}
	close(release)
	<-saved
	<-moved
	if yaw := c.VrCamera().Yaw; yaw != 3 {
		t.Fatalf("the setting to turn all the way round is not used: %v", yaw)
	}
}
