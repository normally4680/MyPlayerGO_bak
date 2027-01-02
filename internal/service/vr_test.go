package service

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/extcat"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/shaders"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// vrFiles are the extension's files.
func vrFiles(abi int) map[string]string {
	return map[string]string{shaders.VrFile: shaders.VrProjectionGLSL(), shaders.VrStamp: fmt.Sprintf(`{"abi":%d}`, abi), "LICENSE.txt": shaders.VrLicense}
}

func switchVr(t *testing.T, a *AppAPI, on bool) {
	t.Helper()
	dir := mpv.VrDir(a.store.DataDir)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	for n, b := range vrFiles(shaders.VrABI) {
		if err := os.WriteFile(filepath.Join(dir, n), []byte(b), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	a.syncExtensions()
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
		t.Fatal("on without its files")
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

// VR 全景播放 is downloaded, updated and removed like every extension.
func TestVrExtensionDownload(t *testing.T) {
	zOK, sumOK := zipOf(t, vrFiles(shaders.VrABI))
	zips := map[string][]byte{"vr-player-1.0.zip": zOK}
	srv := catalogServer(t, zips, []extcat.Entry{{ID: store.VrExtensionID, Version: "1.0", Category: "interact", Size: int64(len(zOK)), SHA256: sumOK, URL: "vr-player-1.0.zip", ABI: shaders.VrABI}}, nil)
	useCatalog(t, srv.URL+"/rel/extensions.json")
	oldClient := extClient
	t.Cleanup(func() { extClient = oldClient })
	extClient = srv.Client
	a := newTestAPI(t)
	a.syncExtensions()
	if e := find(a.store.Snapshot().Extensions, store.VrExtensionID); e.Installed || e.Kind != "download" || vrExtEnabled(a.store.Snapshot()) {
		t.Fatalf("fresh: %+v", e)
	}
	list, err := a.ExtensionInstall(store.VrExtensionID)
	if err != nil {
		t.Fatal(err)
	}
	if e := find(list, store.VrExtensionID); !e.Installed || !e.Enabled || !vrExtEnabled(a.store.Snapshot()) {
		t.Fatalf("installed: %+v", e)
	}
	// One of another ABI is there, but not used.
	stamp := filepath.Join(mpv.VrDir(a.store.DataDir), shaders.VrStamp)
	if err := os.WriteFile(stamp, []byte(`{"abi":99}`), 0o644); err != nil {
		t.Fatal(err)
	}
	a.syncExtensions()
	if e := find(a.store.Snapshot().Extensions, store.VrExtensionID); !e.Installed || !e.Outdated || vrExtEnabled(a.store.Snapshot()) {
		t.Fatalf("another ABI: %+v", e)
	}
	if list, err = a.ExtensionUninstall(store.VrExtensionID); err != nil {
		t.Fatal(err)
	}
	if e := find(list, store.VrExtensionID); e.Installed || vrExtEnabled(a.store.Snapshot()) {
		t.Fatalf("removed: %+v", e)
	}
	if _, err := os.Stat(mpv.VrDir(a.store.DataDir)); !os.IsNotExist(err) {
		t.Fatalf("its folder stayed: %v", err)
	}
}

// Off is remembered with what the film was, so on again is the same, also
// after the film was closed.
func TestVrOffRemembersTheProjection(t *testing.T) {
	dir := t.TempDir()
	st := store.NewManager(dir)
	a := &AppAPI{store: st, mpv: mpv.NewController(dir, st, nil)}
	switchVr(t, a, true)
	req := mpv.PlayRequest{Path: `D:\a\Clip_180_LR.mp4`} // the name says 180
	a.mpv.SetRequestForTest(req)
	for _, m := range []mpv.VrMode{{Enabled: true, Geometry: "360", Stereo: "mono"}, mpv.DefaultVrMode(100)} {
		if err := a.MpvSetVrMode(m, true); err != nil {
			t.Fatal(err)
		}
	}
	want := mpv.VrShape{Geometry: "360", Stereo: "mono", Eye: "left"}
	if m, _ := a.detectVrForFile(req, 5760, 2880); m == nil || m.Enabled || m.Last != want {
		t.Fatalf("%+v", m)
	}
	// Remembered by a version that didn't note it: the name helps.
	_ = st.Update(func(s *store.State) { s.SetVrMemory(vrMemoryKey(req), &store.VrSavedMode{Geometry: "flat"}) })
	if m, _ := a.detectVrForFile(req, 5760, 2880); m == nil || m.Last.Geometry != "180" {
		t.Fatalf("%+v", m)
	}
}
