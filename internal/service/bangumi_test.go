package service

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// fakeBangumi keeps one user's collection. Every subject has n episodes with
// the IDs subject*100+1…, whose sort goes on from the season before.
type fakeBangumi struct {
	mu   sync.Mutex
	down bool
	bad  bool // the token
	n    int
	sort int
	kind map[int]int
	seen map[int]bool // by episode ID
	log  []string
}

func (f *fakeBangumi) count(subject int) (c int) {
	for id := range f.seen {
		if id/100 == subject {
			c++
		}
	}
	return c
}

func (f *fakeBangumi) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	switch {
	case f.down:
		w.WriteHeader(http.StatusBadGateway)
		return
	case f.bad || r.Header.Get("Authorization") != "Bearer tok":
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	var body struct {
		Type int   `json:"type"`
		IDs  []int `json:"episode_id"`
	}
	_ = json.NewDecoder(r.Body).Decode(&body)
	var subject int
	p := r.URL.Path
	q := r.URL.Query()
	list := func(own bool, s int) {
		var out []string
		for i := 1; i <= f.n; i++ {
			e := fmt.Sprintf(`{"id":%d,"ep":%d,"sort":%d}`, s*100+i, i, f.sort+i)
			if own {
				k := 0
				if f.seen[s*100+i] {
					k = 2
				}
				e = fmt.Sprintf(`{"episode":%s,"type":%d}`, e, k)
			}
			out = append(out, e)
		}
		fmt.Fprintf(w, `{"data":[%s],"total":%d}`, strings.Join(out, ","), f.n)
	}
	switch {
	case p == "/v0/me":
		fmt.Fprint(w, `{"username":"ann","nickname":"Ann"}`)
	case p == "/v0/episodes":
		fmt.Sscan(q.Get("subject_id"), &subject)
		list(false, subject)
	case p == "/v0/users/ann/collections":
		var out []string
		for s, k := range f.kind {
			if fmt.Sprint(k) == q.Get("type") && q.Get("subject_type") == "2" {
				out = append(out, fmt.Sprintf(`{"subject_id":%d,"type":%d,"ep_status":%d}`, s, k, f.count(s)))
			}
		}
		fmt.Fprintf(w, `{"data":[%s],"total":%d}`, strings.Join(out, ","), len(out))
	case strings.HasPrefix(p, "/v0/users/ann/collections/"):
		fmt.Sscan(filepath.Base(p), &subject)
		if f.kind[subject] == 0 {
			http.NotFound(w, r)
			return
		}
		fmt.Fprintf(w, `{"subject_id":%d,"type":%d}`, subject, f.kind[subject])
	case strings.HasSuffix(p, "/episodes"):
		fmt.Sscan(filepath.Base(filepath.Dir(p)), &subject)
		if f.kind[subject] == 0 {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		if r.Method == http.MethodGet {
			list(true, subject)
			return
		}
		f.log = append(f.log, fmt.Sprintf("%d: %v = %d", subject, body.IDs, body.Type))
		for _, id := range body.IDs {
			if body.Type == 2 {
				f.seen[id] = true
			} else {
				delete(f.seen, id)
			}
		}
		w.WriteHeader(http.StatusNoContent)
	default:
		fmt.Sscan(filepath.Base(p), &subject)
		f.kind[subject] = body.Type
		f.log = append(f.log, fmt.Sprintf("%d is %d", subject, body.Type))
		w.WriteHeader(http.StatusAccepted)
	}
}

func (f *fakeBangumi) set(g func()) {
	f.mu.Lock()
	defer f.mu.Unlock()
	g()
}

func TestBangumi(t *testing.T) {
	useTrakt(t)
	f := &fakeBangumi{n: 3, sort: 28, kind: map[int]int{400602: bangumi.Done, 7: bangumi.Doing, 999: bangumi.Doing}, seen: map[int]bool{701: true}}
	s := httptest.NewServer(f)
	defer s.Close()
	pace := bangumi.Pace
	bangumi.Pace = time.Millisecond
	bgmOnce = sync.Once{}
	defer func() { bangumi.Pace = pace; bgmOnce, bgmSvc = sync.Once{}, nil }()

	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		// No newer table is asked for: this one is fresh.
		dir := t.TempDir()
		raw, err := os.ReadFile("../bangumi/table.json.gz")
		if err != nil {
			t.Fatal(err)
		}
		_ = os.WriteFile(filepath.Join(dir, "table.json.gz"), raw, 0o644)
		bgmOnce.Do(func() {
			bgmSvc = &bgmService{cl: &bangumi.Client{HTTP: http.DefaultClient, API: s.URL}, tables: &bangumi.Tables{Dir: dir, HTTP: http.DefaultClient}}
		})
		put := func(p string, m scrape.Meta) string {
			if err := a.meta().store.Put("local|"+p, m); err != nil {
				t.Fatal(err)
			}
			return p
		}
		tv := func(source string, id, season, ep int) scrape.Meta {
			return scrape.Meta{Source: source, ID: id, Kind: "tv", Season: season, Episode: ep}
		}
		first := put("/f/01.mkv", tv("tmdb", 209867, 1, 1))  // 400602, finished there
		later := put("/f/30.mkv", tv("tmdb", 209867, 1, 30)) // 515759, its 2nd
		last := put("/f/31.mkv", tv("tmdb", 209867, 1, 31))
		beyond := put("/f/99.mkv", tv("tmdb", 209867, 1, 99)) // more than it has
		own1 := put("/g/01.mkv", tv("bangumi", 7, 1, 1))
		own2 := put("/g/30.mkv", tv("bangumi", 7, 2, 30)) // counted on: its 2nd
		other := put("/h/01.mkv", tv("tmdb", 1396, 1, 1)) // no animation
		film := put("/film.mkv", scrape.Meta{Source: "bangumi", ID: 8, Kind: "movie"})

		told := func(step string, want ...string) {
			t.Helper()
			soon(t, step, func() bool { return a.bgm().idle() })
			f.mu.Lock()
			got := f.log
			f.log = nil
			f.mu.Unlock()
			if !slices.Equal(got, want) {
				t.Fatalf("%s: %q, want %q", step, got, want)
			}
		}
		marked := func(p string) bool {
			return slices.Contains(a.store.Snapshot().Watched, store.MediaID(p))
		}

		if _, err := a.BangumiSignIn("wrong"); err == nil || a.BangumiState().User != "" {
			t.Fatal("a wrong token was taken")
		}
		if st, err := a.BangumiSignIn(" tok\n"); err != nil || st.User != "Ann" || !st.Servers {
			t.Fatalf("sign-in: %+v %v", st, err)
		}
		soon(t, "the first sync", func() bool { st := a.BangumiState(); return st.Synced > 0 && !st.Syncing })
		for p, want := range map[string]bool{first: true, own1: true, own2: false, later: false, beyond: false, other: false, film: false} {
			if marked(p) != want {
				t.Errorf("%s: marked %v", p, !want)
			}
		}
		told("reading changes nothing")

		// Watched to the end: into the collection, the episode, and with the
		// last one the subject is finished.
		see := func(p string, pos float64) {
			req := func() mpv.PlayRequest { return mpv.PlayRequest{Path: p, ServerID: "local"} }
			a.traktObserve(mpv.LiveSnapshot{Running: true, Path: p, TimePos: pos, Duration: 1000, Playing: true}, req)
			a.traktObserve(mpv.LiveSnapshot{}, req)
		}
		see(later, 500)
		told("half of it")
		see(later, 950)
		told("the 2nd", "515759 is 3", "515759: [51575902] = 2")
		see(beyond, 950)
		see(other, 950)
		told("not known there")
		item := func(p string) []store.WatchedItem { return []store.WatchedItem{{ID: store.MediaID(p), Path: p}} }
		a.bgmMarkFiles(append(item(last), item(later)...), true)
		told("the 3rd", "515759: [51575903] = 2")
		f.set(func() { f.seen[51575901] = true; delete(f.seen, 51575903) })
		a.bgmMarkFiles(item(last), true)
		told("the last one missing", "515759: [51575903] = 2", "515759 is 2")
		a.bgmMarkFiles(item(film), true)
		told("a film", "8 is 2")

		// Unwatched again: told, but a finished subject stays finished, and the
		// next sync doesn't mark the file again.
		_ = a.store.Update(func(st *store.State) { st.SetWatched(append(item(first), item(own1)...), false) })
		a.bgmMarkFiles(append(item(first), item(own1)...), false)
		told("unwatched", "7: [701] = 0")
		a.bgmSync(true)
		if marked(first) || marked(own1) {
			t.Fatal("marked again")
		}
		a.bgmMarkFiles(item(first), true)
		a.bgmSync(false)
		if !marked(first) {
			t.Fatal("watched again, but not marked")
		}
		told("seen again", "400602: [40060201] = 2") // finished without its episodes marked

		// Media servers: by the show's TMDB ID; not with the switch off.
		ep := vfs.OutsideItem{Type: "Episode", Show: map[string]string{"tmdb": "209867"}, Season: 1, Episode: 29}
		f.set(func() { f.seen, f.kind = map[int]bool{}, map[int]int{} })
		a.bgmMarkServer(a.bgmDir(), ep, nil, true)
		told("a server's", "515759 is 3", "515759: [51575901] = 2")
		a.BangumiServers(false)
		a.bgmMarkServer(a.bgmDir(), ep, nil, false)
		told("switched off")

		// Out of reach: later. The token ends: asked for again, nothing lost.
		f.set(func() { f.down = true })
		see(own2, 950)
		told("down")
		a.bgmSync(false)
		if a.BangumiState().Error == "" {
			t.Fatal("no error")
		}
		f.set(func() { f.down, f.bad = false, true })
		a.bgmSync(false)
		if st := a.BangumiState(); !st.Lost || st.User != "Ann" {
			t.Fatalf("%+v", st)
		}
		f.set(func() { f.bad = false })
		if st, err := a.BangumiSignIn("tok"); err != nil || st.Lost || st.Servers {
			t.Fatalf("again: %+v %v", st, err)
		}
		soon(t, "the kept one", func() bool { st := a.BangumiState(); return st.Synced > 0 && !st.Syncing })
		told("the kept one", "7 is 3", "7: [702] = 2")
		_ = a.BangumiSignOut()
		see(own2, 950)
		told("signed out")
		if _, err := os.Stat(a.bgmDir()); err == nil {
			t.Fatal("something is left")
		}
	})
}
