package service

import (
	"encoding/binary"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// A film of a media server shows the pictures the server has, also where
// frames are made of local files only; one without shows none then.
func TestServerPreviews(t *testing.T) {
	bif := []byte{0x89, 'B', 'I', 'F', 0x0D, 0x0A, 0x1A, 0x0A}
	u := func(v ...uint32) {
		for _, n := range v {
			bif = binary.LittleEndian.AppendUint32(bif, n)
		}
	}
	u(0, 2, 1000)
	bif = append(bif, make([]byte, 44)...)
	u(0, 88, 10, 92, 0xFFFFFFFF, 96)
	bif = append(bif, 0xFF, 0xD8, 1, 1, 0xFF, 0xD8, 2, 2)
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case strings.HasSuffix(r.URL.Path, "/AuthenticateByName"):
			_ = json.NewEncoder(w).Encode(map[string]any{"AccessToken": "tok", "User": map[string]any{"Id": "u1"}})
		case r.URL.Path == "/Videos/has/index.bif":
			_, _ = w.Write(bif)
		default:
			http.NotFound(w, r)
		}
	}))
	defer s.Close()
	a := &AppAPI{store: store.NewManager(t.TempDir())}
	a.mpv = mpv.NewController(a.store.DataDir, a.store, nil)
	_ = a.store.Update(func(st *store.State) {
		st.Servers = []store.MountServer{{ID: "e", Protocol: "Emby", Address: s.URL, Username: "u", Password: "p"}}
		st.Settings.ScrubPreview = "auto"
	})
	play := func(id string) {
		a.mpv.SetRequestForTest(mpv.PlayRequest{ServerID: "e", ReportItemID: id, Path: s.URL + "/Videos/" + id + "/stream?MediaSourceId=" + id})
	}
	play("has")
	if !a.PlayerPreviewEnabled() {
		t.Fatal("off for a film with pictures")
	}
	if got, _ := a.PlayerThumbnail(12); got != "data:image/jpeg;base64,/9gCAg==" || a.PlayerThumbnailNear(3) != "data:image/jpeg;base64,/9gBAQ==" {
		t.Errorf("pictures %q %q", got, a.PlayerThumbnailNear(3))
	}
	first := a.playerShell().shots
	play("bare")
	if a.PlayerPreviewEnabled() || a.PlayerThumbnailNear(3) != "" || first.ctx.Err() == nil {
		t.Error("a film without pictures")
	}
	_ = a.store.Update(func(st *store.State) { st.Settings.ScrubPreview = "off" })
	play("has")
	if a.PlayerPreviewEnabled() || a.PlayerThumbnailNear(3) != "" {
		t.Error("shown though off")
	}
}

// A position the title doesn't have starts it from the beginning.
func TestDirectDiscStart(t *testing.T) {
	info := &vfs.DiscInfo{Titles: []vfs.DiscTitle{{Playlist: "00001", Duration: 7405, Clips: []vfs.DiscClip{{Clip: "00002"}, {Clip: "00013"}}}}}
	for at, want := range map[float64]float64{0: 0, 61: 61, 7404: 0, 11000: 0} {
		req, err := applyDirectDisc(mpv.PlayRequest{StartSec: at, FromMenu: true, DiscPlaylist: "00001"}, info, func(c string) string { return "http://127.0.0.1/" + c })
		if err != nil || req.StartSec != want {
			t.Errorf("from %v: %v, want %v (%v)", at, req.StartSec, want, err)
		}
	}
}
