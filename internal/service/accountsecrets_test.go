package service

import (
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// An address that signs in by itself isn't sent with the history, the
// songs, the favourites or the marks, and stays on the PC it was played on.
func TestSignedAddressesStayHere(t *testing.T) {
	dav, port := testDav(t)
	pc := newTestPC(t, "Alice", port)
	signed := []string{"https://cdn.example/a.mkv?X-Amz-Signature=S3CRET1&X-Amz-Expires=60", "https://user:S3CRET2@files.example/b.mkv", "https://h.example/c.mkv?sig=S3CRET3", "ftp://user:S3CRET4@nas/d.mkv",
		"https://live.example/f.m3u8?hdnts=S3CRET5", "https://h.example/g.mkv?auth_key=S3CRET6"}
	plain := []string{"https://files.example/e.mkv?quality=high", "smb://nas/films/100% [x]?.mkv", localFile(`Films/50% off.mkv`)}
	_ = pc.a.store.Update(func(s *store.State) {
		for i, p := range append(append([]string{}, signed...), plain...) {
			s.History = append(s.History, store.HistoryEntry{MediaID: "file:" + p, Title: "t", Path: p, ServerID: "url", PlayedAt: int64(100 - i), DurationSec: 10})
			s.Songs = append(s.Songs, store.FavoriteSong{Path: p, ServerID: "url", Title: "t", AddedAt: int64(i + 1)})
			s.FavoriteIDs = append(s.FavoriteIDs, "file:"+p)
			s.Watched = append(s.Watched, "file:"+p)
		}
	})
	pc.sync(t)
	noSecretsIn(t, "signed addresses", dav, []string{"S3CRET1", "S3CRET2", "S3CRET3", "S3CRET4", "S3CRET5", "S3CRET6"})
	doc := readDoc(t, dav)
	for _, sec := range []string{"history", "songs", "favorites", "watched"} {
		if n := len(doc.Sections[sec]); n != len(plain) {
			t.Errorf("%s: %d sent, want %d", sec, n, len(plain))
		}
	}
	if st := pc.a.store.Snapshot(); len(st.History) != 9 || len(st.Songs) != 9 || len(st.FavoriteIDs) != 9 {
		t.Errorf("this PC kept %d, %d, %d", len(st.History), len(st.Songs), len(st.FavoriteIDs))
	}
}
