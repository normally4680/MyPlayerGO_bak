package service

import (
	"path/filepath"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func TestPlayingPlace(t *testing.T) {
	root := t.TempDir()
	a := &AppAPI{store: store.NewManager(t.TempDir())}
	_ = a.store.Update(func(st *store.State) {
		st.Shortcuts = []store.FolderShortcut{{ID: "all", Name: "All", Path: root}, {ID: "tv", Name: "TV", Path: filepath.Join(root, "tv")}}
		st.Servers = []store.MountServer{{ID: "nas", Name: "NAS", Protocol: "SMB", Host: "nas"}, {ID: "jf", Name: "JF", Protocol: "Jellyfin", Address: "http://jf:8096"}}
	})
	for name, c := range map[string]struct {
		req  mpv.PlayRequest
		want PlayingPlace
	}{
		"the nearest folder": {mpv.PlayRequest{DisplayPath: filepath.Join(root, "tv", "剧", "S1", "1.mkv"), ServerID: "local"}, PlayingPlace{Kind: "shortcut", ID: "tv", Path: "/剧/S1", Name: "S1"}},
		"at its root":        {mpv.PlayRequest{DisplayPath: filepath.Join(root, "tv", "1.mkv")}, PlayingPlace{Kind: "shortcut", ID: "tv", Path: "/", Name: "TV"}},
		"a like name":        {mpv.PlayRequest{DisplayPath: filepath.Join(root, "tv2", "1.mkv")}, PlayingPlace{Kind: "shortcut", ID: "all", Path: "/tv2", Name: "tv2"}},
		"no added folder":    {mpv.PlayRequest{DisplayPath: filepath.Join(filepath.Dir(root), "1.mkv")}, PlayingPlace{Kind: "file", Path: filepath.Join(filepath.Dir(root), "1.mkv"), Name: filepath.Base(filepath.Dir(root))}},
		"a share":            {mpv.PlayRequest{Path: "http://127.0.0.1:1/stream/smb/x", DisplayPath: "smb://nas/media/剧/1.mkv", ServerID: "nas"}, PlayingPlace{Kind: "server", ID: "nas", Path: "/media/剧", Name: "剧"}},
		"a media server":     {mpv.PlayRequest{Path: "http://jf:8096/Videos/7/stream", ServerID: "jf", ReportItemID: "7"}, PlayingPlace{Kind: "item", ID: "jf", Item: "7", Name: "JF"}},
		"a channel":          {mpv.PlayRequest{Path: "http://tv/1", Live: true}, PlayingPlace{}},
		"an address":         {mpv.PlayRequest{Path: "https://example.com/a.mkv"}, PlayingPlace{}},
	} {
		if got := a.placeOf(c.req); got != c.want {
			t.Errorf("%s: %+v, want %+v", name, got, c.want)
		}
	}
}
