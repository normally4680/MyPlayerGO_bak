package service

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/webdav"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// nfoShare is a WebDAV share of films in a temp folder.
type nfoShare struct {
	root   string
	srv    store.MountServer
	refuse atomic.Int32 // the answer to every change, 0: none
	only   atomic.Value // string: only to paths with this in them
	tries  atomic.Int32 // files sent
	atOnce atomic.Int32
	most   atomic.Int32
}

func newNfoShare(t *testing.T, id string) *nfoShare {
	s := &nfoShare{root: t.TempDir()}
	h := &webdav.Handler{Prefix: "/dav", FileSystem: webdav.Dir(s.root), LockSystem: webdav.NewMemLS()}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.Method {
		case "PUT", "MOVE", "DELETE":
			if r.Method == "PUT" {
				s.tries.Add(1)
				n := s.atOnce.Add(1)
				defer s.atOnce.Add(-1)
				if n > s.most.Load() {
					s.most.Store(n)
				}
			}
			only, _ := s.only.Load().(string)
			if code := s.refuse.Load(); code != 0 && strings.Contains(r.URL.Path, only) {
				_, _ = io.Copy(io.Discard, r.Body)
				w.WriteHeader(int(code))
				return
			}
		}
		h.ServeHTTP(w, r)
	}))
	t.Cleanup(ts.Close)
	u, _ := url.Parse(ts.URL)
	port, _ := strconv.Atoi(u.Port())
	s.srv = store.MountServer{ID: id, Name: "NAS " + id, Protocol: "WebDAV", Scheme: "http", Host: u.Hostname(), Port: port, Path: "/dav"}
	return s
}

func (s *nfoShare) film(t *testing.T, name string) (key string) {
	t.Helper()
	p := filepath.Join(s.root, name)
	_ = os.MkdirAll(filepath.Dir(p), 0o755)
	if err := os.WriteFile(p, []byte("v"), 0o644); err != nil {
		t.Fatal(err)
	}
	u := url.URL{Scheme: "http", Host: fmt.Sprintf("%s:%d", s.srv.Host, s.srv.Port), Path: "/dav/" + name}
	return s.srv.ID + "|" + u.String()
}

func (s *nfoShare) nfos() (n int) {
	_ = filepath.WalkDir(s.root, func(p string, _ os.DirEntry, _ error) error {
		if strings.HasSuffix(p, ".nfo") {
			n++
		}
		return nil
	})
	return n
}

func hasFile(p string) bool { _, err := os.Stat(p); return err == nil }

func inception(id int) scrape.Meta {
	return scrape.Meta{Source: "tmdb", ID: id, Kind: "movie", Title: "Inception", Year: 2010}
}

func nfoSpeed(t *testing.T) {
	old := []time.Duration{nfoSaveNew, nfoSaveDone, nfoNotifyEvery, nfoNetDelay, nfoLocalDelay, nfoWaitPlaying, nfoAway}
	nfoSaveNew, nfoSaveDone, nfoNotifyEvery, nfoNetDelay, nfoLocalDelay, nfoWaitPlaying, nfoAway =
		time.Millisecond, time.Millisecond, time.Millisecond, time.Millisecond, time.Millisecond, 5*time.Millisecond, 50*time.Millisecond
	t.Cleanup(func() {
		time.Sleep(50 * time.Millisecond) // the last save
		nfoSaveNew, nfoSaveDone, nfoNotifyEvery, nfoNetDelay, nfoLocalDelay, nfoWaitPlaying, nfoAway = old[0], old[1], old[2], old[3], old[4], old[5], old[6]
	})
}

func until(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for end := time.Now().Add(15 * time.Second); !ok(); time.Sleep(5 * time.Millisecond) {
		if time.Now().After(end) {
			t.Fatalf("waited in vain: %s", what)
		}
	}
}

// idle waits until every file's turn has come.
func (q *nfoQueue) idle(t *testing.T) {
	t.Helper()
	until(t, "the queue", func() bool {
		q.mu.Lock()
		defer q.mu.Unlock()
		for _, b := range q.busy {
			if b {
				return false
			}
		}
		return len(q.order) == 0
	})
}

func (q *nfoQueue) left() int {
	q.mu.Lock()
	defer q.mu.Unlock()
	return len(q.st.Queue)
}

func saveNfo(t *testing.T, a *AppAPI, on bool) {
	t.Helper()
	s := a.store.Snapshot().Settings
	s.SaveNfo = on
	if err := a.SaveSettings(s); err != nil {
		t.Fatal(err)
	}
}

func TestNfoQueue(t *testing.T) {
	nfoSpeed(t)
	nas := newNfoShare(t, "nas")
	pc := newTestPC(t, "Alice", 1)
	disk := t.TempDir()
	_ = os.WriteFile(filepath.Join(disk, "Inception.2010.mkv"), []byte("v"), 0o644)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) {
			s.Servers = []store.MountServer{nas.srv, {ID: "jf", Name: "jf", Protocol: "Jellyfin"}}
		})
		ms := a.meta()
		var keys []string
		for i := range 5 {
			keys = append(keys, nas.film(t, fmt.Sprintf("电影 #%d/Inception (2010).mkv", i)))
			_ = ms.store.Put(keys[i], inception(i+1))
		}
		_ = ms.store.Put("local|"+filepath.Join(disk, "Inception.2010.mkv"), inception(9))
		_ = ms.store.Put("jf|http://jf/x.mkv", inception(9))
		_ = ms.store.Put("gone|http://127.0.0.1:1/Inception (2010).mkv", inception(9))

		// Off, as at first: nothing is written, whatever happens.
		if s := store.DefaultState().Settings; s.SaveNfo || !s.WriteNfo {
			t.Error("the default changed")
		}
		ms.nfoMatched(keys[0])
		ms.nfo.idle(t)
		if nas.tries.Load() != 0 {
			t.Fatal("written while off")
		}

		// On: what is matched already, but not while something plays there.
		var playing atomic.Bool
		playing.Store(true)
		ms.nfo.plays = func(id string) bool { return id == "nas" && playing.Load() }
		saveNfo(t, a, true)
		until(t, "this PC's file", func() bool { return hasFile(filepath.Join(disk, "Inception.2010.nfo")) })
		if st := a.NfoStatus(); !st.Running || st.Total != 6 || nas.tries.Load() != 0 {
			t.Errorf("while a film plays: %+v, %d sent", st, nas.tries.Load())
		}
		playing.Store(false)
		ms.nfo.idle(t)
		if st := a.NfoStatus(); st.Running || st.Total != 6 || st.Done != 6 || len(st.Refused) != 0 || nas.nfos() != 5 || ms.nfo.left() != 0 {
			t.Errorf("after the run: %+v, %d NFOs, %d left", st, nas.nfos(), ms.nfo.left())
		}
		if nas.most.Load() != 1 {
			t.Errorf("%d files at once", nas.most.Load())
		}

		// Cancelled, and matched anew.
		at := filepath.Join(nas.root, "电影 #0", "Inception (2010).nfo")
		if err := a.MetaCancel(keys[0]); err != nil {
			t.Fatal(err)
		}
		until(t, "the NFO to go", func() bool { return !hasFile(at) })
		if _, err := a.MetaSaveCustom(keys[0], scrape.Custom{Title: "自己写的", Kind: "movie"}); err != nil {
			t.Fatal(err)
		}
		until(t, "the NFO to come back", func() bool { b, _ := os.ReadFile(at); return strings.Contains(string(b), "自己写的") })
		ms.nfo.idle(t)

		// A share that takes nothing is asked a few times, and named.
		nas.refuse.Store(403)
		nas.tries.Store(0)
		for i := range 4 {
			k := nas.film(t, fmt.Sprintf("新 %d/Inception (2010).mkv", i))
			_ = ms.store.Put(k, inception(20+i))
			ms.nfoMatched(k)
		}
		ms.nfo.idle(t)
		if st := a.NfoStatus(); !slices.Equal(st.Refused, []string{"NAS nas"}) || nas.tries.Load() > 2*nfoFolders || ms.nfo.left() != 4 {
			t.Errorf("refused: %+v, %d sent, %d left", st, nas.tries.Load(), ms.nfo.left())
		}
		time.Sleep(20 * time.Millisecond)
	})

	// The next start tries again.
	nas.refuse.Store(0)
	gw, err := vfs.StartGateway(pc.a.store)
	if err != nil {
		t.Fatal(err)
	}
	pc.ms, pc.a.gateway = nil, gw
	pc.run(func(a *AppAPI) {
		a.meta().nfo.idle(t)
		if st := a.NfoStatus(); nas.nfos() != 9 || len(st.Refused) != 0 {
			t.Errorf("after a restart: %d NFOs, %+v", nas.nfos(), st)
		}
		// Off again: the files stay, and nothing waits.
		saveNfo(t, a, false)
		if nas.nfos() != 9 || a.meta().nfo.left() != 0 || a.NfoStatus().Total != 0 {
			t.Errorf("switched off: %d NFOs", nas.nfos())
		}
		if err := a.MetaCancel(nas.film(t, "电影 #1/Inception (2010).mkv")); err != nil {
			t.Fatal(err)
		}
		a.meta().nfo.idle(t)
		if nas.nfos() != 9 {
			t.Error("deleted while off")
		}
	})
}

// A run that was stopped by the app's end goes on; one the user stopped
// doesn't, and new matches are written all the same.
func TestNfoQueueResumesAndStops(t *testing.T) {
	nfoSpeed(t)
	nas := newNfoShare(t, "nas")
	pc := newTestPC(t, "Alice", 1)
	var keys []string
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) { s.Servers = []store.MountServer{nas.srv}; s.Settings.SaveNfo = true })
		for i := range 6 {
			keys = append(keys, nas.film(t, fmt.Sprintf("%d/Inception (2010).mkv", i)))
		}
		st := scrape.NewStore(filepath.Join(a.store.DataDir, "meta"))
		for i, k := range keys {
			_ = st.Put(k, inception(i+1))
		}
		// As the last run left it, two files done.
		q := map[string]scrape.BesideOp{}
		for _, k := range keys[2:] {
			q[k] = scrape.BesideFill
		}
		b, _ := json.Marshal(nfoState{On: true, Total: 6, Queue: q})
		_ = os.WriteFile(filepath.Join(a.store.DataDir, "meta", "beside.json"), b, 0o644)

		a.meta().nfo.idle(t)
		if st := a.NfoStatus(); nas.nfos() != 4 || st.Done != 6 || hasFile(filepath.Join(nas.root, "0", "Inception (2010).nfo")) {
			t.Fatalf("resumed: %d NFOs, %+v", nas.nfos(), st)
		}

		// Once more from the start, stopped at once.
		saveNfo(t, a, false)
		var hold sync.Mutex
		hold.Lock()
		a.meta().nfo.plays = func(string) bool { hold.Lock(); hold.Unlock(); return false }
		saveNfo(t, a, true)
		a.NfoStop()
		if st := a.NfoStatus(); st.Running || st.Total != 0 {
			t.Errorf("stopped: %+v", st)
		}
		a.meta().nfoMatched(keys[1])
		hold.Unlock()
		a.meta().nfo.idle(t)
		if nas.nfos() != 5 || !hasFile(filepath.Join(nas.root, "1", "Inception (2010).nfo")) {
			t.Errorf("after stopping: %d NFOs", nas.nfos())
		}
	})
}

// A server that doesn't answer is left alone for a while, and nothing is lost.
func TestNfoQueueAway(t *testing.T) {
	nfoSpeed(t)
	nas := newNfoShare(t, "nas")
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) { s.Servers = []store.MountServer{nas.srv} })
		ms := a.meta()
		for i := range 8 {
			_ = ms.store.Put(nas.film(t, fmt.Sprintf("%d/Inception (2010).mkv", i)), inception(i+1))
		}
		nas.refuse.Store(502)
		nfoAway = 300 * time.Millisecond
		saveNfo(t, a, true)
		until(t, "three failures", func() bool { return nas.tries.Load() >= nfoStrikes })
		ms.nfo.idle(t)
		if ms.nfo.left() != 8 || len(a.NfoStatus().Refused) != 0 {
			t.Errorf("%d left, %+v", ms.nfo.left(), a.NfoStatus())
		}
		nas.refuse.Store(0)
		until(t, "the server's return", func() bool { return nas.nfos() == 8 })
		ms.nfo.idle(t)
	})
}

// Files that always fail don't keep the others from their turn.
func TestNfoQueueSomeAlwaysFail(t *testing.T) {
	nfoSpeed(t)
	nas := newNfoShare(t, "nas")
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) { s.Servers = []store.MountServer{nas.srv} })
		ms := a.meta()
		for i := range 8 {
			name := fmt.Sprintf("b%d/Inception (2010).mkv", i)
			if i < nfoStrikes {
				name = "a-bad" + name
			}
			_ = ms.store.Put(nas.film(t, name), inception(i+1))
		}
		nas.only.Store("a-bad")
		nas.refuse.Store(502)
		saveNfo(t, a, true)
		until(t, "the good ones", func() bool { return nas.nfos() == 8-nfoStrikes })
		nas.refuse.Store(0)
		until(t, "the others", func() bool { return nas.nfos() == 8 })
		ms.nfo.idle(t)
	})
}

// One that fails while the others are written gets its turn again, but not
// for ever.
func TestNfoQueueOneFails(t *testing.T) {
	nfoSpeed(t)
	nas := newNfoShare(t, "nas")
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) { s.Servers = []store.MountServer{nas.srv} })
		ms := a.meta()
		for i, name := range []string{"a-bad", "b", "c"} {
			_ = ms.store.Put(nas.film(t, name+"/Inception (2010).mkv"), inception(i+1))
		}
		nas.only.Store("a-bad")
		nas.refuse.Store(502)
		saveNfo(t, a, true)
		until(t, "the good ones", func() bool { return nas.nfos() == 2 })
		nas.refuse.Store(0)
		until(t, "the bad one", func() bool { return nas.nfos() == 3 })
		ms.nfo.idle(t)
		if n := ms.nfo.left(); n != 0 {
			t.Errorf("%d left", n)
		}
		// Alone, with no other to come after it: a few tries, then no more.
		nas.refuse.Store(502)
		key := nas.film(t, "a-bad2/Inception (2010).mkv")
		_ = ms.store.Put(key, inception(9))
		ms.nfo.add(key, scrape.BesideWrite)
		until(t, "its tries", func() bool {
			ms.nfo.mu.Lock()
			defer ms.nfo.mu.Unlock()
			return ms.nfo.again[key] > nfoAgain && !ms.nfo.busy["nas"]
		})
		if n := ms.nfo.left(); n != 1 {
			t.Errorf("%d kept for the next start", n)
		}
	})
}

// A folder that can't be written to is skipped and named; the rest of its
// share isn't.
func TestNfoQueueLockedFolder(t *testing.T) {
	nfoSpeed(t)
	nas := newNfoShare(t, "nas")
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) { s.Servers = []store.MountServer{nas.srv} })
		ms := a.meta()
		for i, name := range []string{"a 锁/Inception (2010).mkv", "a 锁/Inception.2010.1080p.mkv", "b/Inception (2010).mkv", "c/Inception (2010).mkv", "d/Inception (2010).mkv", "e/Inception (2010).mkv"} {
			_ = ms.store.Put(nas.film(t, name), inception(i+1))
		}
		nas.only.Store("a 锁")
		nas.refuse.Store(403)
		saveNfo(t, a, true)
		ms.nfo.idle(t)
		if st := a.NfoStatus(); nas.nfos() != 4 || !slices.Equal(st.Refused, []string{"NAS nas/a 锁"}) || ms.nfo.left() != 2 || st.Running {
			t.Errorf("%d NFOs, %+v, %d left", nas.nfos(), st, ms.nfo.left())
		}
		if n := nas.tries.Load(); n > 4+2 {
			t.Errorf("%d files sent", n)
		}
		// Off and on again, it is tried once more.
		nas.refuse.Store(0)
		saveNfo(t, a, false)
		saveNfo(t, a, true)
		ms.nfo.idle(t)
		if st := a.NfoStatus(); nas.nfos() != 6 || len(st.Refused) != 0 {
			t.Errorf("open again: %d NFOs, %+v", nas.nfos(), st)
		}
	})
}

func TestNfoFolderNames(t *testing.T) {
	a := newTestAPI(t)
	_ = a.store.Update(func(s *store.State) {
		s.Servers = []store.MountServer{{ID: "smb", Name: "NAS", Protocol: "SMB", Host: "nas", Path: "films"}, {ID: "all", Name: "All", Protocol: "SMB", Host: "nas"}}
	})
	q := &nfoQueue{a: a}
	for key, want := range map[string]string{
		"smb|smb://nas/films/a.mkv": "NAS", "smb|smb://nas/films/x/问 #1/a.mkv": "NAS/问 #1", "all|smb://nas/films/a.mkv": "All/films",
		"local|/home/x/a.mkv": "/home/x", "local|/a.mkv": "/", `local|D:\m\a.mkv`: `D:\m`,
	} {
		_, server := q.placeOf(key)
		if got := q.folderName(folderOf(key), server); got != want {
			t.Errorf("%s: %q, want %q", key, got, want)
		}
	}
}

func TestNfoTakes(t *testing.T) {
	a := newTestAPI(t)
	_ = a.store.Update(func(s *store.State) {
		s.Servers = []store.MountServer{{ID: "smb", Protocol: "SMB", Host: "nas"}, {ID: "emby", Protocol: "Emby"}, {ID: "plex", Protocol: "Plex"},
			{ID: "drive", Protocol: "WebDAV", Host: "quark-1" + drives.HostSuffix, Scheme: "http"}, {ID: "dav", Protocol: "WebDAV", Host: "nas"}}
	})
	q := &nfoQueue{a: a}
	for key, want := range map[string]bool{
		`local|D:\m\a.mkv`: true, "smb|smb://nas/s/a.mkv": true, "dav|http://nas/a.iso": true, "emby|http://e/a.mkv": false, "plex|http://p/a.mkv": false,
		"drive|http://x/a.mkv": false, "other|smb://nas/a.mkv": false, `local|D:\m\a.flac`: false, `local|D:\m\a.jpg`: false, "local|": false, "x": false,
	} {
		if q.takes(key) != want {
			t.Errorf("%s: %v", key, !want)
		}
	}
	for key, want := range map[string]string{"smb|smb://nas/Films/x/a.mkv": "smb|Films", "dav|http://nas/x/a.mkv": "dav"} {
		if got, _ := q.placeOf(key); got != want {
			t.Errorf("%s: %q", key, got)
		}
	}
}
