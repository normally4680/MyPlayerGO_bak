package scrape

import (
	"context"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"maps"
	"os"
	"path"
	"reflect"
	"slices"
	"strings"
	"testing"
)

func (f memFolder) Put(name string, data []byte, replace bool) error {
	p := path.Join(f.dir, name)
	if f.fs.refuse != nil {
		if err := f.fs.refuse("put", p); err != nil {
			return err
		}
	}
	if _, there := f.fs.files[p]; there && !replace {
		return fs.ErrExist
	}
	f.fs.files[p] = string(data)
	return nil
}

func (f memFolder) Remove(name string) error {
	p := path.Join(f.dir, name)
	if f.fs.refuse != nil {
		if err := f.fs.refuse("remove", p); err != nil {
			return err
		}
	}
	delete(f.fs.files, p)
	return nil
}

func newMem(paths ...string) *memFS {
	m := &memFS{files: map[string]string{}}
	for _, p := range paths {
		m.files[p] = "v"
	}
	return m
}

// added are the files that weren't there at first, sorted.
func (m *memFS) added(before map[string]string) string {
	var out []string
	for p := range m.files {
		if _, ok := before[p]; !ok {
			out = append(out, p)
		}
	}
	slices.Sort(out)
	return strings.Join(out, "\n")
}

func lines(s ...string) string { return strings.Join(s, "\n") }

// onDisk is a scraper that sees fs, with a cache of its own ("another computer").
func onDisk(t *testing.T, f *fakeTMDB, m *memFS) *Scraper {
	sc := newTestScraper(f, t.TempDir(), keyV3)
	sc.Locate = m.locate
	return sc
}

func cached(sc *Scraper, name string) string {
	b, _ := os.ReadFile(sc.store.ImagePath(name))
	return string(b)
}

func put(t *testing.T, sc *Scraper, key string, m Meta) {
	t.Helper()
	if err := sc.store.Put(key, m); err != nil {
		t.Fatal(err)
	}
}

func write(t *testing.T, sc *Scraper, op BesideOp, keys ...string) {
	t.Helper()
	for _, k := range keys {
		if err := sc.WriteBeside(k, op); err != nil {
			t.Fatalf("%s: %v", k, err)
		}
	}
}

func auto(t *testing.T, sc *Scraper, key string) Meta {
	t.Helper()
	m, err := sc.Auto(context.Background(), key, nameOfKey(key))
	if err != nil {
		t.Fatalf("%s: %v", key, err)
	}
	return m
}

// plain gives a fake entry a poster and backdrop of its own.
func (f *fakeTMDB) plain(paths ...string) {
	for _, p := range paths {
		f.objects[p].(map[string]any)["images"] = map[string]any{}
	}
}

// Everything that matters about a film comes back from its files on a new
// computer, without asking anybody.
func TestBesideRoundTrip(t *testing.T) {
	const film = "/电影/A & B: \"Tale\" <1>/A & B (2010).mkv"
	disk := newMem(film)
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	_ = sc.store.writeImage("p_w500.jpg", []byte("\xff\xd8\xffPOSTER"))
	_ = sc.store.writeImage("b_w1280.jpg", []byte("\xff\xd8\xffFANART"))
	key := "srv|" + film
	in := Meta{Source: "tmdb", ID: 27205, Kind: "movie", Title: `A & B <"x"> ]]>`, OriginalTitle: "Ａ и Б -- 'c'", Year: 2010,
		Overview: "第一段。\n\n第二段 & <b>不是标签</b>\x0b", Tagline: "标语", Genres: []string{"科幻", "动作冒险"}, Rating: 8.369, RuntimeMin: 148,
		Poster: "p_w500.jpg", Backdrop: "b_w1280.jpg", Cast: []Person{{Name: "甲 \"乙\"", Role: "他 / 她"}, {Name: "No Role"}},
		Studios: []string{"S & Co."}, Directors: []string{"D"}, Writers: []string{"W1", "W2"}, OfficialRating: "PG-13", Locked: true}
	put(t, sc, key, in)
	before := maps.Clone(disk.files)
	write(t, sc, BesideFill, key)
	stem := strings.TrimSuffix(film, ".mkv")
	if got, want := disk.added(before), lines(stem+"-fanart.jpg", stem+"-poster.jpg", stem+".nfo"); got != want {
		t.Fatalf("files:\n%s", got)
	}
	// It is XML to a strict reader too.
	dec := xml.NewDecoder(strings.NewReader(disk.files[stem+".nfo"]))
	for {
		if _, err := dec.Token(); err == io.EOF {
			break
		} else if err != nil {
			t.Fatalf("%v in\n%s", err, disk.files[stem+".nfo"])
		}
	}

	pc := onDisk(t, f, disk)
	m := auto(t, pc, key)
	if f.calls() != 0 {
		t.Errorf("%d requests", f.calls())
	}
	if cached(pc, m.Poster) != "\xff\xd8\xffPOSTER" || cached(pc, m.Backdrop) != "\xff\xd8\xffFANART" {
		t.Errorf("pictures %q %q", m.Poster, m.Backdrop)
	}
	want := in
	want.Overview = strings.TrimSuffix(in.Overview, "\x0b")
	want.Locked, want.Local, want.Own, want.Poster, want.Backdrop, want.FetchedAt = false, true, true, m.Poster, m.Backdrop, m.FetchedAt
	if !reflect.DeepEqual(m, want) {
		t.Errorf("read back\n%+v\nwritten\n%+v", m, want)
	}
	// What was read from there isn't written there.
	after := maps.Clone(disk.files)
	write(t, pc, BesideWrite, key)
	write(t, sc, BesideWrite, key)
	if !maps.Equal(after, disk.files) {
		t.Error("written again with nothing new")
	}
}

func TestBesideSeveralFilms(t *testing.T) {
	disk := newMem("/m/La La Land 2016.mkv", "/m/F1狂飙飞车.2025.mkv", "/m/Other.mkv")
	f := newFake(t, keyV3)
	f.plain("/movie/100", "/movie/313369")
	sc := onDisk(t, f, disk)
	keys := []string{"srv|/m/La La Land 2016.mkv", "srv|/m/F1狂飙飞车.2025.mkv"}
	before := maps.Clone(disk.files)
	for _, k := range keys {
		auto(t, sc, k)
	}
	write(t, sc, BesideWrite, keys...)
	if got, want := disk.added(before), lines(
		"/m/F1狂飙飞车.2025-fanart.jpg", "/m/F1狂飙飞车.2025-poster.jpg", "/m/F1狂飙飞车.2025.nfo",
		"/m/La La Land 2016-fanart.jpg", "/m/La La Land 2016-poster.jpg", "/m/La La Land 2016.nfo"); got != want {
		t.Fatalf("files:\n%s", got)
	}
	pc := onDisk(t, f, disk)
	calls := f.calls()
	for i, id := range []int{313369, 100} {
		m := auto(t, pc, keys[i])
		if m.Source != "tmdb" || m.ID != id || !strings.Contains(cached(pc, m.Poster), fmt.Sprintf("/poster%d.jpg", id)) || len(m.Cast) != maxCast || m.Cast[1].Role != "Role 1" {
			t.Errorf("%s: %+v", keys[i], m)
		}
	}
	if f.calls() != calls {
		t.Error("the network was asked")
	}
}

const tlou = "/剧集/The Last of Us/Season 1/The.Last.of.Us.S01E0"

func TestBesideShow(t *testing.T) {
	disk := newMem(tlou+"3.mkv", tlou+"4.mkv")
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	k3, k4 := "srv|"+tlou+"3.mkv", "srv|"+tlou+"4.mkv"
	before := maps.Clone(disk.files)
	first := auto(t, sc, k3)
	write(t, sc, BesideWrite, k3)
	// The next one still gets its own title and picture, with the show's NFO there.
	m := auto(t, sc, k4)
	if m.Source != "tmdb" || m.Own || m.EpisodeTitle != "第4集" || m.Still == "" {
		t.Fatalf("episode after the show's files: %+v", m)
	}
	write(t, sc, BesideWrite, k4)
	if got, want := disk.added(before), lines(
		tlou+"3-thumb.jpg", tlou+"3.nfo", tlou+"4-thumb.jpg", tlou+"4.nfo",
		"/剧集/The Last of Us/clearlogo.png", "/剧集/The Last of Us/fanart.jpg", "/剧集/The Last of Us/poster.jpg", "/剧集/The Last of Us/tvshow.nfo"); got != want {
		t.Fatalf("files:\n%s", got)
	}
	if ep := disk.files[tlou+"3.nfo"]; strings.Contains(ep, "<uniqueid") || !strings.Contains(ep, "<season>1</season>") {
		t.Errorf("the show's ID is given as the episode's:\n%s", ep)
	}

	pc := onDisk(t, f, disk)
	calls := f.calls()
	got := auto(t, pc, k3)
	if f.calls() != calls {
		t.Errorf("%d requests", f.calls()-calls)
	}
	for name, p := range map[string][2]string{"poster": {got.Poster, first.Poster}, "backdrop": {got.Backdrop, first.Backdrop}, "logo": {got.Logo, first.Logo}, "still": {got.Still, first.Still}} {
		if cached(pc, p[0]) == "" || cached(pc, p[0]) != cached(sc, p[1]) {
			t.Errorf("%s %q", name, p[0])
		}
	}
	got.Poster, got.Backdrop, got.Logo, got.Still, got.FetchedAt = first.Poster, first.Backdrop, first.Logo, first.Still, first.FetchedAt
	got.Local, got.Own = false, false
	for i := range first.Cast {
		first.Cast[i].Profile = "" // actors' photos aren't written
	}
	if !reflect.DeepEqual(got, first) {
		t.Errorf("read back\n%+v\nscraped\n%+v", got, first)
	}
	// An episode without its NFO, and no network allowed: the show's will do.
	delete(disk.files, tlou+"4.nfo")
	pc = onDisk(t, f, disk)
	if m, ok := pc.readLocal(k4, nameOfKey(k4)); !ok || m.ID != 100088 || m.Episode != 4 || f.calls() != calls {
		t.Errorf("offline: %+v", m)
	}
}

// A folder that isn't the show's own gets files for the episodes only.
func TestBesideMixedFolders(t *testing.T) {
	for _, c := range []struct {
		dir   string
		more  []string
		shows bool
	}{
		{"/x/The Last of Us", nil, true},
		{"/x/The Last of Us (2023)", []string{"The.Last.of.Us.S01E04.mkv", "NCOP/x.mkv"}, true},
		{"/x/最后生还者 第一季", nil, true},
		{"/x/The Last of Us", []string{"Inception.2010.mkv"}, false},
		{"/x/The Last of Us", []string{"Some.Other.Show.S01E01.mkv"}, false},
		{"/x/New Stuff", nil, false},
		{"/x/剧集", nil, false},
		{"/x/Downloads", nil, false},
	} {
		disk := newMem(c.dir + "/The.Last.of.Us.S01E03.mkv")
		for _, n := range c.more {
			disk.files[c.dir+"/"+n] = "v"
		}
		f := newFake(t, keyV3)
		sc := onDisk(t, f, disk)
		key := "srv|" + c.dir + "/The.Last.of.Us.S01E03.mkv"
		auto(t, sc, key)
		write(t, sc, BesideWrite, key)
		_, nfo := disk.files[c.dir+"/tvshow.nfo"]
		_, poster := disk.files[c.dir+"/poster.jpg"]
		_, ep := disk.files[c.dir+"/The.Last.of.Us.S01E03.nfo"]
		if nfo != c.shows || poster != c.shows || !ep {
			t.Errorf("%s %v: tvshow.nfo %v, poster %v, episode %v", c.dir, c.more, nfo, poster, ep)
		}
		if !c.shows {
			// The entry is known by the episode alone.
			if m := auto(t, onDisk(t, f, disk), key); m.ID != 100088 || !m.Own || m.EpisodeTitle != "第3集" || m.Overview == "" || m.Poster == "" {
				t.Errorf("%s: read back %+v", c.dir, m)
			}
		}
	}
}

const (
	lala    = "/m/La La Land (2016)/La.La.Land.2016.mkv"
	lalaKey = "srv|" + lala
	lalaTo  = "/m/La La Land (2016)/La.La.Land.2016"
)

// What someone else put there stays as it is, whatever happens to the match.
func TestBesideForeignFiles(t *testing.T) {
	for name, theirs := range map[string]map[string]string{
		"NFO":                  {lalaTo + ".nfo": "<movie><title>x</title></movie>"},
		"NFO, other case":      {"/m/La La Land (2016)/LA.LA.LAND.2016.NFO": "<movie><tmdbid>1</tmdbid></movie>"},
		"notes named so":       {lalaTo + ".nfo": "release notes"},
		"movie.nfo":            {"/m/La La Land (2016)/movie.nfo": "<movie><tagline>t</tagline></movie>"},
		"pictures":             {lalaTo + "-poster.png": "P", "/m/La La Land (2016)/fanart.jpg": "F", lalaTo + "-logo.png": "L"},
		"pictures, short name": {"/m/La La Land (2016)/folder.jpg": "P", "/m/La La Land (2016)/background.webp": "F", "/m/La La Land (2016)/clearlogo.png": "L"},
	} {
		t.Run(name, func(t *testing.T) {
			disk := newMem(lala)
			maps.Copy(disk.files, theirs)
			before := maps.Clone(disk.files)
			f := newFake(t, keyV3)
			sc := onDisk(t, f, disk)
			check := func(step string, nfo bool) {
				t.Helper()
				for p, b := range before {
					if disk.files[p] != b {
						t.Errorf("%s: %s changed", step, p)
					}
				}
				want := ""
				if nfo && strings.HasPrefix(name, "pictures") {
					want = lalaTo + ".nfo"
				}
				if got := disk.added(before); got != want {
					t.Errorf("%s: added\n%s", step, got)
				}
			}
			if _, err := sc.Apply(context.Background(), lalaKey, "tmdb", "movie", 313369, 0, 0); err != nil {
				t.Fatal(err)
			}
			write(t, sc, BesideWrite, lalaKey)
			check("matched", true)
			if _, err := sc.Apply(context.Background(), lalaKey, "tmdb", "movie", 100, 0, 0); err != nil {
				t.Fatal(err)
			}
			write(t, sc, BesideWrite, lalaKey)
			check("corrected", true)
			_ = sc.store.Block(lalaKey, 1)
			write(t, sc, BesideDrop, lalaKey)
			check("cancelled", false)
		})
	}
}

func TestBesideCorrectedAndCancelled(t *testing.T) {
	disk := newMem(lala, "/m/La La Land (2016)/La.La.Land.2016.zh.srt")
	f := newFake(t, keyV3)
	f.plain("/movie/100", "/movie/313369")
	sc := onDisk(t, f, disk)
	before := maps.Clone(disk.files)
	auto(t, sc, lalaKey)
	write(t, sc, BesideWrite, lalaKey)
	old := maps.Clone(disk.files)

	// The poster of the film before, next to the file, isn't the new one's.
	m, err := sc.Apply(context.Background(), lalaKey, "tmdb", "movie", 100, 0, 0)
	if err != nil || !strings.Contains(cached(sc, m.Poster), "/poster100.jpg") || !strings.Contains(cached(sc, m.Backdrop), "/backdrop100.jpg") {
		t.Fatalf("corrected: %v, poster %q", err, cached(sc, m.Poster))
	}
	write(t, sc, BesideWrite, lalaKey)
	if disk.added(before) != lines(lalaTo+"-fanart.jpg", lalaTo+"-poster.jpg", lalaTo+".nfo") || disk.files[lalaTo+"-poster.jpg"] == old[lalaTo+"-poster.jpg"] || !strings.Contains(disk.files[lalaTo+".nfo"], ">100<") {
		t.Fatalf("not rewritten: %s", disk.added(before))
	}

	// Another computer that matches everything again keeps the choice, but not
	// when the user wants it matched automatically.
	pc := onDisk(t, f, disk)
	job := Job{Key: lalaKey, Name: "La.La.Land.2016.mkv", Force: true}
	if m, err := pc.auto(context.Background(), job); err != nil || m.ID != 100 || !m.Own {
		t.Errorf("matched again: %v %+v", err, m)
	}
	job.Reset = true
	if m, err := pc.auto(context.Background(), job); err != nil || m.ID != 313369 || !strings.Contains(cached(pc, m.Poster), "/poster313369.jpg") {
		t.Errorf("reset: %v %+v", err, m)
	}

	// The user's own data too, title and all.
	if _, err := sc.SaveCustom(context.Background(), lalaKey, Custom{Title: "我的片名", Kind: "movie", Year: 2001, Poster: "none"}); err != nil {
		t.Fatal(err)
	}
	write(t, sc, BesideWrite, lalaKey)
	if _, there := disk.files[lalaTo+"-poster.jpg"]; there {
		t.Error("a poster the user took away stays")
	}
	pc = onDisk(t, f, disk)
	job.Reset = false
	if m, err := pc.auto(context.Background(), job); err != nil || m.Title != "我的片名" || m.Year != 2001 {
		t.Errorf("own data: %v %+v", err, m)
	}

	// Edited by the user, it is theirs.
	mine := strings.Replace(disk.files[lalaTo+".nfo"], "我的片名", "改过的", 1)
	ours := disk.files[lalaTo+".nfo"]
	disk.files[lalaTo+".nfo"] = mine
	if _, err := sc.Apply(context.Background(), lalaKey, "tmdb", "movie", 313369, 0, 0); err != nil {
		t.Fatal(err)
	}
	write(t, sc, BesideWrite, lalaKey)
	if disk.files[lalaTo+".nfo"] != mine {
		t.Error("an edited NFO was overwritten")
	}
	disk.files[lalaTo+".nfo"] = ours
	write(t, sc, BesideWrite, lalaKey)

	_ = sc.store.Block(lalaKey, 1)
	sc.Discard(lalaKey)
	write(t, sc, BesideDrop, lalaKey)
	if !maps.Equal(disk.files, before) {
		t.Errorf("left after cancelling: %s", disk.added(before))
	}
}

// A file that came since the folder was listed is someone else's.
func TestBesideStaleListing(t *testing.T) {
	disk := newMem(lala)
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	auto(t, sc, lalaKey)
	disk.files[lalaTo+".nfo"], disk.files[lalaTo+"-poster.jpg"] = "theirs", "theirs"
	write(t, sc, BesideWrite, lalaKey, lalaKey)
	if disk.files[lalaTo+".nfo"] != "theirs" || disk.files[lalaTo+"-poster.jpg"] != "theirs" || len(disk.files) != 3 {
		t.Errorf("%s", disk.added(nil))
	}
}

// A film that came since its folder was listed gets its files all the same.
func TestBesideNewFilm(t *testing.T) {
	disk := newMem(lala)
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	auto(t, sc, lalaKey)
	write(t, sc, BesideWrite, lalaKey)
	const film = "La.La.Land.2016.1080p"
	dir := path.Dir(lala)
	key := strings.TrimSuffix(lalaKey, path.Base(lala)) + film + ".mkv"
	disk.files[path.Join(dir, film+".mkv")] = "v"
	m, _ := sc.store.Get(lalaKey)
	put(t, sc, key, m)
	write(t, sc, BesideWrite, key)
	if disk.files[path.Join(dir, film+".nfo")] == "" {
		t.Errorf("nothing written for it:\n%s", disk.added(nil))
	}
}

// A computer whose sources know nothing of a film keeps what another one
// wrote.
func TestBesideNothingFound(t *testing.T) {
	disk := newMem(lala)
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	auto(t, sc, lalaKey)
	write(t, sc, BesideWrite, lalaKey)
	pc := onDisk(t, f, disk)
	pc.OnDrop = func(string) { t.Error("dropped") }
	auto(t, pc, lalaKey)
	clear(f.search)
	if _, err := pc.auto(context.Background(), Job{Key: lalaKey, Name: "La.La.Land.2016.mkv", Force: true}); !errors.Is(err, ErrNoMatch) {
		t.Fatal(err)
	}
	if m, ok := pc.store.Get(lalaKey); !ok || m.ID != 313369 {
		t.Errorf("lost: %+v", m)
	}
}

// Taken away but not yet deleted, the files don't bring the match back.
func TestBesideDiscard(t *testing.T) {
	disk := newMem(lala)
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	if _, err := sc.Apply(context.Background(), lalaKey, "tmdb", "movie", 100, 0, 0); err != nil {
		t.Fatal(err)
	}
	write(t, sc, BesideWrite, lalaKey)
	_ = sc.store.Forget(lalaKey)
	sc.Discard(lalaKey)
	if m := auto(t, sc, lalaKey); m.ID != 313369 || m.Own {
		t.Errorf("matched from the old NFO: %+v", m)
	}
}

// A show corrected episode by episode keeps its files until the last one,
// and loses them with it.
func TestBesideShowCorrected(t *testing.T) {
	disk := newMem(tlou+"3.mkv", tlou+"4.mkv")
	f := newFake(t, keyV3)
	f.plain("/tv/100088", "/tv/123249")
	for _, e := range []string{"3", "4"} {
		f.objects["/tv/123249/season/1/episode/"+e] = map[string]any{"name": "E" + e, "still_path": "/other" + e + ".jpg"}
	}
	sc := onDisk(t, f, disk)
	keys := []string{"srv|" + tlou + "3.mkv", "srv|" + tlou + "4.mkv"}
	before := maps.Clone(disk.files)
	for _, k := range keys {
		auto(t, sc, k)
	}
	write(t, sc, BesideWrite, keys...)
	show := "/剧集/The Last of Us/"
	for i, k := range keys {
		if _, err := sc.Apply(context.Background(), k, "tmdb", "tv", 123249, 1, 3+i); err != nil {
			t.Fatal(err)
		}
		write(t, sc, BesideWrite, k)
		if got := strings.Contains(disk.files[show+"tvshow.nfo"], "123249"); got != (i == 1) {
			t.Fatalf("after %d corrected, the show's NFO is the new one's: %v", i+1, got)
		}
		if i == 0 {
			// The one corrected names its own show meanwhile.
			if m := auto(t, onDisk(t, f, disk), k); m.ID != 123249 || m.EpisodeTitle != "E3" || m.Title != "恋爱中的换装娃娃" {
				t.Errorf("read back %+v", m)
			}
		}
	}
	if !strings.Contains(disk.files[show+"poster.jpg"], "/poster123249.jpg") {
		t.Errorf("the show's poster: %q", disk.files[show+"poster.jpg"])
	}
	for i, k := range keys {
		_ = sc.store.Block(k, 1)
		write(t, sc, BesideDrop, k)
		if _, there := disk.files[show+"tvshow.nfo"]; there != (i == 0) {
			t.Errorf("after %d cancelled, tvshow.nfo there: %v", i+1, there)
		}
	}
	if !maps.Equal(disk.files, before) {
		t.Errorf("left: %s", disk.added(before))
	}
}

// Wherever a correction breaks off, the next try finishes it.
func TestBesideBrokenOff(t *testing.T) {
	f := newFake(t, keyV3)
	f.plain("/movie/100", "/movie/313369")
	broken := errors.New("connection lost")
	var want map[string]string
	for step := 0; ; step++ {
		disk := newMem(lala)
		sc := onDisk(t, f, disk)
		auto(t, sc, lalaKey)
		write(t, sc, BesideWrite, lalaKey)
		if _, err := sc.Apply(context.Background(), lalaKey, "tmdb", "movie", 100, 0, 0); err != nil {
			t.Fatal(err)
		}
		n := 0
		disk.refuse = func(string, string) error {
			if n++; n > step {
				return broken
			}
			return nil
		}
		err := sc.WriteBeside(lalaKey, BesideWrite)
		disk.refuse = nil
		if err == nil {
			if step != 5 || !maps.Equal(want, disk.files) {
				t.Errorf("done in %d steps, %d files", step, len(disk.files))
			}
			return
		}
		if !errors.Is(err, broken) {
			t.Fatal(err)
		}
		write(t, sc, BesideWrite, lalaKey)
		if want == nil {
			want = maps.Clone(disk.files)
		}
		if !maps.Equal(want, disk.files) || len(want) != 4 || !strings.Contains(want[lalaTo+"-poster.jpg"], "/poster100.jpg") {
			t.Errorf("after breaking off at %d: %s", step, disk.added(nil))
		}
	}
}

// A server that can only write in place may keep the beginning of a file: it
// isn't read, and is written over.
func TestBesideCutFiles(t *testing.T) {
	disk := newMem(lala)
	f := newFake(t, keyV3)
	sc := onDisk(t, f, disk)
	auto(t, sc, lalaKey)
	write(t, sc, BesideWrite, lalaKey)
	whole := maps.Clone(disk.files)
	nfo, poster := whole[lalaTo+".nfo"], whole[lalaTo+"-poster.jpg"]
	disk.files[lalaTo+".nfo"], disk.files[lalaTo+"-poster.jpg"] = nfo[:len(nfo)/2], poster[:4]
	if m := auto(t, onDisk(t, f, disk), lalaKey); m.Own || m.ID != 313369 {
		t.Errorf("read from half a file: %+v", m)
	}
	write(t, sc, BesideWrite, lalaKey)
	if !maps.Equal(whole, disk.files) {
		t.Error("not mended")
	}
	// Only the pictures are missing: the first run was stopped there.
	delete(disk.files, lalaTo+"-poster.jpg")
	write(t, onceMore(t, f, disk, sc), BesideFill, lalaKey)
	if !maps.Equal(whole, disk.files) {
		t.Error("the poster wasn't added")
	}
}

// onceMore is sc after a restart: the same cache, nothing remembered.
func onceMore(t *testing.T, f *fakeTMDB, disk *memFS, sc *Scraper) *Scraper {
	out := newTestScraper(f, sc.store.dir, keyV3)
	out.Locate = disk.locate
	return out
}

func TestBesideNever(t *testing.T) {
	sure := Meta{Source: "tmdb", ID: 5, Kind: "movie", Title: "Inception", Year: 2010, Locked: true}
	with := func(f func(*Meta)) Meta { m := sure; m.Locked = false; f(&m); return m }
	for name, c := range map[string]struct {
		file string
		m    Meta
	}{
		"inside a disc":             {"/m/Inception/BDMV/STREAM/00001.m2ts", sure},
		"inside a DVD":              {"/m/Inception/VIDEO_TS/VTS_01_1.vob", sure},
		"a trailer":                 {"/m/Inception (2010)/Inception-trailer.mkv", sure},
		"music":                     {"/m/Inception (2010)/01 Time.flac", sure},
		"a picture":                 {"/m/Inception (2010)/a.jpg", sure},
		"from an NFO":               {"/m/Inception (2010).mkv", with(func(m *Meta) { m.Source = "nfo" })},
		"only its poster":           {"/m/Inception (2010).mkv", with(func(m *Meta) { m.Source = "local" })},
		"another year":              {"/m/Inception (2014).mkv", with(func(m *Meta) {})},
		"a near title":              {"/m/Incepted.mkv", with(func(m *Meta) {})},
		"a short title alone":       {"/m/Home.mkv", with(func(m *Meta) { m.Title = "Home" })},
		"a title given, not said":   {"/m/abc.mkv", with(func(m *Meta) {})},
		"an episode nobody knows":   {"/m/Show/Show.S01E99.mkv", with(func(m *Meta) { m.Kind, m.Title, m.Season, m.Episode = "tv", "Show", 1, 99 })},
		"a show without an episode": {"/m/Show/Show.mkv", with(func(m *Meta) { m.Kind, m.Title, m.Locked = "tv", "Show", true })},
	} {
		disk := newMem(c.file)
		sc := onDisk(t, newFake(t, keyV3), disk)
		inner := disk.locate
		sc.Locate = func(key string) (Folder, string, bool) {
			_, p, _ := strings.Cut(key, "|")
			if !isVideoName(p) {
				return memFolder{disk, path.Dir(p)}, path.Base(p), true
			}
			return inner(key)
		}
		put(t, sc, "srv|"+c.file, c.m)
		write(t, sc, BesideFill, "srv|"+c.file)
		write(t, sc, BesideWrite, "srv|"+c.file)
		if len(disk.files) != 1 {
			t.Errorf("%s: %s", name, disk.added(nil))
		}
	}
	// A film that is gone gets nothing either.
	disk := newMem("/m/x/Other.mkv")
	sc := onDisk(t, newFake(t, keyV3), disk)
	put(t, sc, "srv|/m/x/Inception.2010.mkv", sure)
	write(t, sc, BesideFill, "srv|/m/x/Inception.2010.mkv")
	if len(disk.files) != 1 {
		t.Errorf("gone: %s", disk.added(nil))
	}
	// But an exact name does.
	disk = newMem("/m/Inception.mkv", "/m/Other.mkv")
	sc = onDisk(t, newFake(t, keyV3), disk)
	put(t, sc, "srv|/m/Inception.mkv", with(func(*Meta) {}))
	write(t, sc, BesideFill, "srv|/m/Inception.mkv")
	if len(disk.files) != 3 {
		t.Errorf("an exact title: %s", disk.added(nil))
	}
}

// A disc keeps its files in its own folder, on this PC (the key is the
// folder) and on a share (the folder is named like a file).
func TestBesideDisc(t *testing.T) {
	const disc = "/m/Inception.2010.UHD.Blu-ray"
	for _, remote := range []bool{false, true} {
		disk := newMem(disc+"/BDMV/index.bdmv", "/m/Other.mkv")
		f := newFake(t, keyV3)
		at := func(sc *Scraper) *Scraper {
			sc.Locate = func(string) (Folder, string, bool) {
				if remote {
					return memFolder{disk, "/m"}, path.Base(disc), true
				}
				return memFolder{disk, disc}, "", true
			}
			return sc
		}
		sc := at(onDisk(t, f, disk))
		_ = sc.store.writeImage("p.jpg", []byte("P"))
		put(t, sc, "srv|"+disc, Meta{Source: "tmdb", ID: 27205, Kind: "movie", Title: "盗梦空间", Year: 2010, Poster: "p.jpg"})
		before := maps.Clone(disk.files)
		write(t, sc, BesideFill, "srv|"+disc)
		if got := disk.added(before); got != lines(disc+"/movie.nfo", disc+"/poster.jpg") {
			t.Fatalf("remote %v: %s", remote, got)
		}
		pc := at(onDisk(t, f, disk))
		if m := auto(t, pc, "srv|"+disc); m.ID != 27205 || m.Title != "盗梦空间" || cached(pc, m.Poster) != "P" || f.calls() != 0 {
			t.Errorf("remote %v: %+v", remote, m)
		}
		_ = sc.store.Block("srv|"+disc, 1)
		write(t, sc, BesideDrop, "srv|"+disc)
		if !maps.Equal(before, disk.files) {
			t.Errorf("remote %v: left %s", remote, disk.added(before))
		}
	}
}

// Two videos of one name share an NFO: neither takes the other's away.
func TestBesideSameName(t *testing.T) {
	disk := newMem("/m/Inception.2010.mkv", "/m/Inception.2010.mp4")
	sc := onDisk(t, newFake(t, keyV3), disk)
	a, b := "srv|/m/Inception.2010.mkv", "srv|/m/Inception.2010.mp4"
	put(t, sc, a, Meta{Source: "tmdb", ID: 1, Kind: "movie", Title: "One", Year: 2010, Locked: true})
	put(t, sc, b, Meta{Source: "tmdb", ID: 2, Kind: "movie", Title: "Two", Year: 2010, Locked: true})
	write(t, sc, BesideWrite, a, b)
	_ = sc.store.Block(b, 1)
	write(t, sc, BesideDrop, b)
	if !strings.Contains(disk.files["/m/Inception.2010.nfo"], "One") {
		t.Errorf("%s", disk.files["/m/Inception.2010.nfo"])
	}
}

// Bangumi has an entry for each season; the show's folder is the first's.
func TestBesideSeasonsOfTheirOwn(t *testing.T) {
	disk := newMem("/番/Show/Season 1/Show S01E01.mkv", "/番/Show/Season 2/Show S02E01.mkv")
	sc := newOpenScraper(newFakeOpen(t), t.TempDir(), "bangumi")
	sc.Locate = disk.locate
	keys := []string{"srv|/番/Show/Season 1/Show S01E01.mkv", "srv|/番/Show/Season 2/Show S02E01.mkv"}
	for i, k := range keys {
		put(t, sc, k, Meta{Source: "bangumi", ID: 11 + i, Kind: "tv", Title: []string{"Show", "Show 第二季"}[i], Season: 1 + i, Episode: 1, EpisodeTitle: "x"})
	}
	if got := sc.BesideKeys(); !slices.Equal(got, keys) {
		t.Fatalf("order %q", got)
	}
	write(t, sc, BesideFill, keys...)
	write(t, sc, BesideWrite, keys...)
	if !strings.Contains(disk.files["/番/Show/tvshow.nfo"], `"bangumi" default="true">11<`) {
		t.Errorf("%s", disk.files["/番/Show/tvshow.nfo"])
	}
	pc := newOpenScraper(newFakeOpen(t), t.TempDir(), "bangumi")
	pc.Locate = disk.locate
	for i, k := range keys {
		if m := auto(t, pc, k); m.Source != "bangumi" || m.ID != 11+i || m.Season != 1+i || m.Title != []string{"Show", "Show 第二季"}[i] {
			t.Errorf("%s: %+v", k, m)
		}
	}
}

// An entry of the user's own source keeps its text ID, and is an NFO's like
// any other where that source isn't set up.
func TestBesideOwnSource(t *testing.T) {
	src := OwnID("http://127.0.0.1:1")
	disk := newMem("/m/DEMO-123.mp4", "/m/x.mkv")
	sc := newOpenScraper(newFakeOpen(t), t.TempDir(), "bangumi")
	sc.Locate = disk.locate
	const ref = "site:DEMO-123 & <x>"
	put(t, sc, "srv|/m/DEMO-123.mp4", Meta{Source: src, ID: refID(ref), Ref: ref, Kind: "movie", Title: "DEMO-123 Title", Adult: true})
	write(t, sc, BesideFill, "srv|/m/DEMO-123.mp4")
	for _, has := range []bool{true, false} {
		pc := newOpenScraper(newFakeOpen(t), t.TempDir(), "bangumi")
		pc.Locate = disk.locate
		if has {
			cfg := pc.cfg
			pc.cfg = func() Config {
				c := cfg()
				c.Own = []OwnSource{{ID: src, Name: "x", Kind: OwnJSON, URL: "http://127.0.0.1:1"}}
				return c
			}
		}
		m := auto(t, pc, "srv|/m/DEMO-123.mp4")
		if !m.Adult || m.Title != "DEMO-123 Title" || has && (m.Source != src || m.ID != refID(ref) || m.Ref != ref) || !has && (m.Source != "nfo" || m.ID != 0) {
			t.Errorf("source there %v: %+v", has, m)
		}
	}
}
