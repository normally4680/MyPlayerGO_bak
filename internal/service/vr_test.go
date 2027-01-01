package service

import (
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func switchVr(t *testing.T, a *AppAPI, on bool) {
	t.Helper()
	exts := append([]store.ExtensionItem(nil), a.store.Snapshot().Extensions...)
	for i := range exts {
		if exts[i].ID == store.VrExtensionID {
			exts[i].Enabled = on
		}
	}
	if err := a.saveExtensions(exts); err != nil {
		t.Fatal(err)
	}
}

func TestVrSwitchWithoutPlayer(t *testing.T) {
	a := newTestAPI(t)
	if vrExtEnabled(a.store.Snapshot()) {
		t.Fatal("on by default")
	}
	switchVr(t, a, true)
	if !vrExtEnabled(a.store.Snapshot()) {
		t.Fatal("not switched on")
	}
	switchVr(t, a, false)
}

func TestVrDetectionFollowsSwitchAndMemory(t *testing.T) {
	dir := t.TempDir()
	st := store.NewManager(dir)
	a := &AppAPI{store: st, mpv: mpv.NewController(dir, st, nil)}
	vr, film := mpv.PlayRequest{Path: `D:\a\Clip_180_LR.mp4`}, mpv.PlayRequest{Path: `D:\a\Film.mkv`}
	if m, on := a.detectVrForFile(vr, 5760, 2880); m != nil || on {
		t.Fatalf("switched off: %+v %v", m, on)
	}
	switchVr(t, a, true)
	if m, on := a.detectVrForFile(vr, 5760, 2880); !on || m == nil || m.Geometry != "180" {
		t.Fatalf("%+v %v", m, on)
	}
	if m, on := a.detectVrForFile(film, 3840, 1920); !on || m != nil {
		t.Fatalf("a film: %+v %v", m, on)
	}

	// Watched flat, the VR film keeps its button; a film doesn't get one.
	for _, r := range []mpv.PlayRequest{vr, film} {
		a.mpv.SetRequestForTest(r)
		if err := a.MpvSetVrMode(mpv.DefaultVrMode(100), true); err != nil {
			t.Fatal(err)
		}
	}
	if m, _ := a.detectVrForFile(vr, 5760, 2880); m == nil || m.Enabled || !m.Detected {
		t.Fatalf("%+v", m)
	}
	if m, _ := a.detectVrForFile(film, 3840, 1920); m == nil || m.Enabled || m.Detected {
		t.Fatalf("%+v", m)
	}
}
