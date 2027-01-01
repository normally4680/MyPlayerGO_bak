package service

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
)

// Two versions of a film are two downloads, and each plays its own.
func TestDownloadVersions(t *testing.T) {
	srv := newDLTestServer(t)
	hd, uhd := randBytes(40<<10), randBytes(90<<10)
	srv.put("/items/f1", hd)
	srv.put("/versions/f2", uhd)
	dt := newDLTest(t, srv.jfServer())
	t.Cleanup(func() { stopDownloads(t, dt.d) })
	dt.d.start()
	stream := func(v string) string {
		return "http://127.0.0.1/Videos/f1/stream?static=true&api_key=k&MediaSourceId=" + v
	}
	req := func(v string, n int) DownloadRequest {
		return DownloadRequest{ServerID: "jf", Path: "/m/film.mkv", RemoteID: "f1", Title: "Film", StreamURL: stream(v), SizeBytes: int64(n)}
	}
	play := func(v string) mpv.PlayRequest {
		return mpv.PlayRequest{ServerID: "jf", Path: stream(v), DisplayPath: "/m/film.mkv", ReportItemID: "f1"}
	}
	one, two := req("f1", len(hd)), req("f2", len(uhd))
	if _, err := dt.d.add([]DownloadRequest{one}); err != nil {
		t.Fatal(err)
	}
	a := waitState(t, dt.d, dlID("jf", one.Path), "done")
	if p, _, ok := matchLocalCopy(dt.d.doneItems(), play("f2"), fileExists); ok {
		t.Fatalf("the 4K version plays %s", p)
	}
	if e, _ := dt.d.estimate([]DownloadRequest{two}); e.Already != 0 || e.Count != 1 {
		t.Fatalf("estimate of the other version: %+v", e)
	}
	if _, err := dt.d.add([]DownloadRequest{two}); err != nil {
		t.Fatal(err)
	}
	b := waitState(t, dt.d, dt.d.idFor(two), "done")
	if a.ID == b.ID || a.LocalPath == b.LocalPath {
		t.Fatalf("one download for two versions: %+v %+v", a, b)
	}
	for _, c := range []struct {
		v    string
		want []byte
		id   string
	}{{"f1", hd, a.ID}, {"f2", uhd, b.ID}} {
		p, id, ok := matchLocalCopy(dt.d.doneItems(), play(c.v), fileExists)
		got, _ := os.ReadFile(p)
		if !ok || id != c.id || string(got) != string(c.want) {
			t.Errorf("version %s plays %q (%s)", c.v, p, id)
		}
		// What is playing now is found again by its file.
		now := play(c.v)
		now.Path, now.LocalCopy = p, true
		if _, id, _ := matchLocalCopy(dt.d.doneItems(), now, fileExists); id != c.id {
			t.Errorf("playing %s is taken for %s", c.id, id)
		}
	}
	// Known already: added again, nothing new.
	st, _ := dt.d.add([]DownloadRequest{one, two})
	if len(st.Items) != 2 {
		t.Errorf("%d downloads", len(st.Items))
	}
}

// A download from before versions were noted still plays its item.
func TestDownloadWithoutVersion(t *testing.T) {
	p := filepath.Join(t.TempDir(), "film.mkv")
	_ = os.WriteFile(p, []byte("x"), 0o644)
	old := []dlEntry{{DownloadItem: DownloadItem{ID: "1", ServerID: "jf", RemoteID: "f1", LocalPath: p, State: "done"}}}
	r := mpv.PlayRequest{ServerID: "jf", Path: "http://h/Videos/f1/stream?MediaSourceId=f1", ReportItemID: "f1"}
	if _, _, ok := matchLocalCopy(old, r, fileExists); !ok {
		t.Error("an old download isn't played")
	}
}
