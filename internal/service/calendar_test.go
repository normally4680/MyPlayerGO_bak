package service

import (
	"bytes"
	"compress/gzip"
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
	"testing"
	"time"
	_ "time/tzdata"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

func zone(t *testing.T, name string) *time.Location {
	t.Helper()
	l, err := time.LoadLocation(name)
	if err != nil {
		t.Fatal(err)
	}
	return l
}

func at(s string) time.Time {
	t, err := time.Parse("2006-01-02 15:04", s)
	if err != nil {
		panic(err)
	}
	return t
}

func TestCalendarPlace(t *testing.T) {
	sh, tk, ny := zone(t, "Asia/Shanghai"), zone(t, "Asia/Tokyo"), zone(t, "America/New_York")
	weekly := func(first, end string) bangumi.Air {
		a := bangumi.Air{Begin: at(first), First: at(first), Every: 7}
		if end != "" {
			a.End = at(end)
		}
		return a
	}
	list := func(dates ...string) (out []bangumi.EpisodeText) {
		for i, d := range dates {
			out = append(out, bangumi.EpisodeText{Episode: bangumi.Episode{Ep: float64(i + 1), Air: d}})
		}
		return out
	}
	half := weekly("2026-10-06 15:30", "") // Wednesday 00:30 in Japan
	one := weekly("2026-10-05 17:00", "")  // Tuesday 02:00 in Japan, 01:00 in China
	moved := bangumi.Air{Begin: at("1999-10-20 10:00"), First: at("2005-01-16 10:00"), Every: 7}
	now := at("2026-12-30 05:00") // a Wednesday everywhere
	for _, c := range []struct {
		what  string
		loc   *time.Location
		show  bangumi.Show
		air   bangumi.Air
		known bool
		list  []bangumi.EpisodeText
		eps   int
		now   time.Time
		want  string // "day at ep", "" for none
	}{
		{"half past midnight in Japan", sh, bangumi.Show{Weekday: 3}, half, true, nil, 0, now, "2 2026-12-29 23:30 13"},
		{"there", tk, bangumi.Show{Weekday: 3}, half, true, nil, 0, now, "3 2026-12-30 00:30 13"},
		{"in New York", ny, bangumi.Show{Weekday: 3}, half, true, nil, 0, now, "2 2026-12-29 10:30 13"},
		{"one o'clock here", sh, bangumi.Show{Weekday: 1}, one, true, nil, 0, now, "2 2026-12-29 01:00 13"},
		{"no more than there are", sh, bangumi.Show{Weekday: 1}, one, true, nil, 12, now, ""},
		{"its last", sh, bangumi.Show{Weekday: 1}, one, true, nil, 13, now, "2 2026-12-29 01:00 13"},
		{"the first week", sh, bangumi.Show{}, half, true, nil, 12, at("2026-10-05 00:00"), "2 2026-10-06 23:30 1"},
		{"not begun", sh, bangumi.Show{}, half, true, nil, 12, at("2026-10-04 15:59"), ""},
		{"Sunday's last minute", sh, bangumi.Show{}, half, true, nil, 0, at("2027-01-03 15:59"), "2 2026-12-29 23:30 13"},
		{"Monday's first", sh, bangumi.Show{}, half, true, nil, 0, at("2027-01-03 16:00"), "2 2027-01-05 23:30 14"},
		{"ended last week", sh, bangumi.Show{}, weekly("2026-10-04 07:30", "2026-12-27 07:30"), true, nil, 0, now, ""},
		{"ends this week", sh, bangumi.Show{}, weekly("2026-10-07 13:30", "2026-12-30 13:30"), true, nil, 13, now, "3 2026-12-30 21:30 13"},
		{"counted from later", sh, bangumi.Show{}, moved, true, nil, 0, now, "7 2027-01-03 18:00 0"},
		{"the list knows", sh, bangumi.Show{}, half, true, list("2026-12-16", "2026-12-23", "2026-12-30"), 0, now, "2 2026-12-29 23:30 3"},
		{"by the evening before", sh, bangumi.Show{}, one, true, list("2026-12-21", "2026-12-28", "2027-01-04"), 0, now, "2 2026-12-29 01:00 2"},
		{"a week without one", sh, bangumi.Show{}, half, true, list("2026-12-16", "2026-12-23", "2027-01-06"), 0, now, ""},
		{"a week later than counted", sh, bangumi.Show{}, half, true, list("2026-12-16", "2026-12-30"), 2, now, "2 2026-12-29 23:30 2"},
		{"the list a day off", sh, bangumi.Show{}, half, true, list("2026-12-24", "2026-12-31"), 0, now, "2 2026-12-29 23:30 2"},
		{"all of the list is over", sh, bangumi.Show{}, half, true, list("2026-12-16", "2026-12-23"), 0, now, ""},
		{"days not known yet", sh, bangumi.Show{}, half, true, list("2026-12-23", "2099"), 0, now, "2 2026-12-29 23:30 13"},
		{"the list ends", sh, bangumi.Show{}, half, true, list("2026-10-07"), 0, now, "2 2026-12-29 23:30 13"},
		{"only the day", sh, bangumi.Show{Weekday: 5, Date: "2026-10-09"}, bangumi.Air{}, false, nil, 13, now, "5 - 0"},
		{"only the day, over", sh, bangumi.Show{Weekday: 5, Date: "2026-10-09"}, bangumi.Air{}, false, nil, 12, now, ""},
		{"only the day, nothing known", sh, bangumi.Show{Weekday: 5, Date: "2026-10-09"}, bangumi.Air{}, false, nil, 0, now, "5 - 0"},
		{"a single one, long ago", sh, bangumi.Show{Weekday: 1, Date: "2026-10-05"}, bangumi.Air{}, false, list("2026-10-05"), 0, now, ""},
		{"next one in January", sh, bangumi.Show{Weekday: 1, Date: "2026-10-05"}, bangumi.Air{}, false, list("2026-12-21", "2027-01-11"), 0, now, ""},
		{"the day and the list", sh, bangumi.Show{Weekday: 5, Date: "2026-10-09"}, bangumi.Air{}, false, list("2026-12-25", "2027-01-01"), 12, now, "5 - 2"},
		{"the day, next season", sh, bangumi.Show{Weekday: 5, Date: "2027-01-08"}, bangumi.Air{}, false, nil, 12, now, ""},
		{"all at once, long ago", sh, bangumi.Show{Weekday: 2}, bangumi.Air{Begin: at("2026-10-19 16:00"), End: at("2026-10-19 16:00")}, true, nil, 10, now, ""},
		{"once, this week", sh, bangumi.Show{}, bangumi.Air{Begin: at("2027-01-01 12:00"), First: at("2027-01-01 12:00"), Every: bangumi.Once}, true, nil, 0, now, "5 2027-01-01 20:00 1"},
		{"every day: today", sh, bangumi.Show{}, bangumi.Air{Begin: at("2026-12-20 10:00"), First: at("2026-12-20 10:00"), Every: 1}, true, nil, 0, now, "3 2026-12-30 18:00 11"},
		// New York's clocks go back on 1 November 2026, forward on 14 March 2027.
		{"summer time", ny, bangumi.Show{}, half, true, nil, 0, at("2026-10-28 12:00"), "2 2026-10-27 11:30 4"},
		{"winter time", ny, bangumi.Show{}, half, true, nil, 0, at("2026-11-04 12:00"), "2 2026-11-03 10:30 5"},
		{"a week of 167 hours", ny, bangumi.Show{}, weekly("2027-02-01 04:30", ""), true, nil, 0, at("2027-03-10 12:00"), "1 2027-03-15 00:30 7"},
	} {
		p, ok := placeOf(c.show, c.air, c.known, c.list, c.eps, c.now.In(c.loc))
		got := ""
		if ok {
			when := "-"
			if !p.at.IsZero() {
				when = p.at.In(c.loc).Format("2006-01-02 15:04")
			}
			got = fmt.Sprintf("%d %s %d", p.day, when, p.ep)
		}
		if got != c.want {
			t.Errorf("%s: %q, want %q", c.what, got, c.want)
		}
	}
}

func TestCoverFrom(t *testing.T) {
	for in, want := range map[string]string{
		"http://lain.bgm.tv/pic/cover/l/1c/b4/390200_Z9jPp.jpg":        "https://lain.bgm.tv/r/400/pic/cover/l/1c/b4/390200_Z9jPp.jpg",
		"https://lain.bgm.tv/r/800/pic/cover/l/1c/b4/390200_Z9jPp.jpg": "https://lain.bgm.tv/r/400/pic/cover/l/1c/b4/390200_Z9jPp.jpg",
		"http://127.0.0.1/pic/cover/l/x.jpg":                           "",
	} {
		if got := coverFrom(in, ""); got != want {
			t.Errorf("%s: %s", in, got)
		}
	}
	if got := coverFrom("http://lain.bgm.tv/pic/a.jpg", "http://m/x/"); got != "http://m/x/r/400/pic/a.jpg" {
		t.Error(got)
	}
}

/* ---------- Stand-ins ---------- */

// calWorld is Bangumi and TMDB on this computer. The show is subject 900, the
// second half (from 13 on) of season 1 of TMDB's 7000; 901 has no TMDB ID.
type calWorld struct {
	*httptest.Server
	mu    sync.Mutex
	calls []string
	down  bool
	slow  chan struct{} // TMDB's 7001 waits for it
}

func (w *calWorld) called(part string) (n int) {
	w.mu.Lock()
	defer w.mu.Unlock()
	for _, c := range w.calls {
		if strings.Contains(c, part) {
			n++
		}
	}
	return n
}

const calJPEG = "\xff\xd8\xff\xe0 a picture"

func (w *calWorld) ServeHTTP(rw http.ResponseWriter, r *http.Request) {
	w.mu.Lock()
	w.calls = append(w.calls, r.URL.RequestURI())
	down := w.down
	w.mu.Unlock()
	if down {
		rw.WriteHeader(http.StatusBadGateway)
		return
	}
	p := r.URL.Path
	eps := func(own bool) string {
		var out []string
		for i := 1; i <= 12; i++ {
			e := fmt.Sprintf(`{"id":%d,"ep":%d,"sort":%d,"airdate":"%s","name":"JP%d","name_cn":"第%d话的标题","desc":"story %d","duration_seconds":1420}`, i, i, i+12, at("2026-10-14 00:00").AddDate(0, 0, 7*(i-1)).Format(time.DateOnly), i, i, i)
			if own {
				k := 0
				if i <= 2 {
					k = 2
				}
				e = fmt.Sprintf(`{"episode":%s,"type":%d}`, e, k)
			}
			out = append(out, e)
		}
		return fmt.Sprintf(`{"data":[%s],"total":12}`, strings.Join(out, ","))
	}
	img := `"images":{"large":"http://lain.bgm.tv/pic/cover/l/%d.jpg"}`
	switch {
	case p == "/calendar":
		item := func(id int, name, cn, date string, day int) string {
			return fmt.Sprintf(`{"id":%d,"name":%q,"name_cn":%q,"air_date":%q,"air_weekday":%d,"rating":{"score":7.5},"collection":{"doing":%d},`+img+`}`, id, name, cn, date, day, id, id)
		}
		fmt.Fprintf(rw, `[{"items":[%s,%s]},{"items":[%s]}]`, item(900, "ショー2", "节目&amp;二 第二季", "2026-10-14", 3), item(901, "別の", "别的", "2026-10-09", 5), item(902, "遅い", "慢", "2026-10-09", 5))
	case p == "/v0/search/subjects":
		fmt.Fprint(rw, `{"data":[{"id":900,"eps":12},{"id":901,"eps":24},{"id":902,"eps":0}],"total":3}`)
	case p == "/v0/episodes" && r.URL.Query().Get("subject_id") == "900":
		fmt.Fprint(rw, eps(false))
	case p == "/v0/users/-/collections/900/episodes":
		fmt.Fprint(rw, eps(true))
	case p == "/v0/users/ann/collections" && r.URL.Query().Get("type") == "3" && r.URL.Query().Get("subject_type") == "2":
		fmt.Fprint(rw, `{"data":[{"subject_id":900,"type":3,"ep_status":2,"subject":{"eps":12}}],"total":1}`)
	case strings.HasPrefix(p, "/v0/users/ann/collections"):
		fmt.Fprint(rw, `{"data":[],"total":0}`)
	case strings.HasPrefix(p, "/v0/subjects/") && strings.HasSuffix(p, "/characters"):
		fmt.Fprint(rw, `[{"name":"角色","actors":[{"name":"声优"}]}]`)
	case strings.HasPrefix(p, "/v0/subjects/"):
		id, _ := strconv.Atoi(filepath.Base(p))
		fmt.Fprintf(rw, `{"id":%d,"type":2,"name":"別の","name_cn":"别的","summary":"Bangumi的简介","date":"2026-10-09","eps":12,"meta_tags":["TV","恋爱"],"images":{"large":"https://lain.bgm.tv/pic/cover/l/%d.jpg"}}`, id, id)
	case strings.HasPrefix(p, "/r/400/pic/cover/"):
		rw.Header().Set("Content-Type", "image/jpeg")
		_, _ = io.WriteString(rw, calJPEG)
	case p == "/tmdb/tv/7000" || p == "/tmdb/tv/7001":
		if p == "/tmdb/tv/7001" {
			<-w.slow
		}
		fmt.Fprint(rw, `{"id":7000,"name":"节目","original_name":"ショー","first_air_date":"2025-01-05","overview":"TMDB的简介","genres":[{"name":"动画"}],"poster_path":"/poster.jpg","backdrop_path":"/back.jpg","images":{"logos":[{"file_path":"/logo.png","iso_639_1":"zh"}]},"credits":{"cast":[{"name":"Voice","character":"Hero"}]}}`)
	case p == "/tmdb/tv/7000/season/1":
		var out []string
		for i := 1; i <= 24; i++ {
			out = append(out, fmt.Sprintf(`{"episode_number":%d,"name":"第 %d 集","overview":"overview %d","still_path":"/still%05d.jpg","runtime":24}`, i, i, i, i))
		}
		fmt.Fprintf(rw, `{"episodes":[%s]}`, strings.Join(out, ","))
	case strings.HasPrefix(p, "/img/"):
		rw.Header().Set("Content-Type", "image/jpeg")
		_, _ = io.WriteString(rw, calJPEG)
	default:
		http.NotFound(rw, r)
	}
}

// useCalendar gives a PC whose Bangumi and TMDB are stand-ins, at a fixed
// time in Shanghai.
func useCalendar(t *testing.T, a *AppAPI) (*calWorld, *calendar) {
	t.Helper()
	w := &calWorld{slow: make(chan struct{})}
	w.Server = httptest.NewServer(w)
	pace := bangumi.Pace
	bangumi.Pace = time.Millisecond
	dir := t.TempDir()
	var rows, air []string
	rows = append(rows, "[7000,1,13,900]", "[7000,1,1,899]", "[7001,1,1,902]")
	// 900 from 14 October on, Wednesdays 15:00 UTC.
	air = append(air, fmt.Sprintf("[900,%d,%d,7,0]", at("2026-10-14 15:00").Unix()/60, at("2026-10-14 15:00").Unix()/60))
	raw := fmt.Sprintf(`{"rows":[%s],"air":[%s]}`, strings.Join(rows, ","), strings.Join(air, ","))
	_ = os.WriteFile(filepath.Join(dir, "table.json.gz"), gzipped(t, raw), 0o644)
	bgmOnce = sync.Once{}
	bgmOnce.Do(func() {
		bgmSvc = &bgmService{cl: &bangumi.Client{HTTP: http.DefaultClient, API: w.URL}, tables: &bangumi.Tables{Dir: dir, HTTP: http.DefaultClient}}
	})
	t.Cleanup(func() {
		w.CloseClientConnections()
		w.Close()
		bangumi.Pace = pace
		bgmOnce, bgmSvc = sync.Once{}, nil
	})
	_ = a.store.Update(func(st *store.State) {
		s := &st.Settings
		s.TmdbKey, s.TMDBAPIURL, s.TMDBImageURL, s.BangumiAPIURL, s.BangumiImageURL = "key", w.URL+"/tmdb", w.URL+"/img", w.URL, w.URL
	})
	c := a.calendar()
	c.now = func() time.Time { return at("2026-12-28 05:00").Add(time.Since(calStart)) }
	c.loc = func() *time.Location { return zone(t, "Asia/Shanghai") }
	c.hc = http.DefaultClient
	calStart = time.Now()
	return w, c
}

var calStart time.Time

// hush waits for what the calendar does on its own, and lets it tell nothing
// more: the next test has other services in the same places.
func (c *calendar) hush() {
	c.quiet.Store(true)
	c.work.Wait()
	c.telling.Lock()
	defer c.telling.Unlock()
}

// fakeJellyfin has one series, TMDB's 7000, with a season of 15: the subject's
// first three are its last. The user has watched the 14th, half of the 15th.
func fakeJellyfin(t *testing.T) *httptest.Server {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		switch p := r.URL.Path; {
		case p == "/Users/AuthenticateByName":
			fmt.Fprint(w, `{"AccessToken":"tok","User":{"Id":"u1"}}`)
		case p == "/Users/u1/Items" && q.Get("IncludeItemTypes") == "Series,Season":
			fmt.Fprint(w, `{"Items":[{"Id":"other","Type":"Series","Name":"Other","ProductionYear":2025,"ProviderIds":{"Tmdb":"1"}},
				{"Id":"s1","Type":"Series","Name":"Show","ProductionYear":2025,"ProviderIds":{"Tmdb":"7000","Tvdb":"5"}},
				{"Id":"s1-1","Type":"Season","SeriesId":"s1","IndexNumber":1,"ProviderIds":{}}]}`)
		case p == "/Shows/s1/Episodes":
			var out []string
			for i := 1; i <= 16; i++ {
				more := ""
				switch i {
				case 14:
					more = `,"UserData":{"Played":true}`
				case 15:
					more = `,"UserData":{"PlaybackPositionTicks":7200000000}`
				case 16:
					more = `,"LocationType":"Virtual"`
				}
				out = append(out, fmt.Sprintf(`{"Id":"e%d","Type":"Episode","Name":"E%d","SeriesName":"Show","SeriesId":"s1","IndexNumber":%d,"ParentIndexNumber":1,"RunTimeTicks":14400000000,"Path":"/m/e%d.mkv","MediaSources":[{"Id":"m%d","Container":"mkv","Size":100}]%s}`, i, i, i, i, i, more))
			}
			fmt.Fprintf(w, `{"Items":[%s]}`, strings.Join(out, ","))
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(s.Close)
	return s
}

// fakeFnOS tells no IDs: the show is known by TMDB's title and year.
func fakeFnOS(t *testing.T) *httptest.Server {
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		data := "null"
		switch p := strings.TrimPrefix(r.URL.Path, "/v/api/v1"); p {
		case "/login":
			data = `{"token":"tok"}`
		case "/item/list":
			data = `{"total":2,"list":[{"guid":"tv0","type":"TV","title":"节目","first_air_date":"1999-01-01"},{"guid":"tv1","type":"TV","title":"节目","first_air_date":"2025-01-05"}]}`
		case "/item/tv1":
			data = `{"guid":"tv1","type":"TV","title":"节目"}`
		case "/item/se1":
			data = `{"guid":"se1","type":"Season","parent_guid":"tv1","season_number":1}`
		case "/season/list/tv1":
			data = `[{"guid":"se1","type":"Season","season_number":1}]`
		case "/episode/list/se1":
			data = `[{"guid":"f13","season_number":1,"episode_number":13,"duration":1440},{"guid":"f17","season_number":1,"episode_number":17,"duration":1440,"watched":1}]`
		}
		fmt.Fprintf(w, `{"code":0,"data":%s}`, data)
	}))
	t.Cleanup(s.Close)
	return s
}

func addServers(a *AppAPI, l ...store.MountServer) {
	_ = a.store.Update(func(st *store.State) {
		for _, s := range l {
			st.Servers = append(st.Servers, vfs.NormalizeServer(s))
		}
	})
}

func touch(t *testing.T, p string) string {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(p, []byte("film"), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func byID(s CalendarState, id int) (CalendarItem, bool) {
	i := slices.IndexFunc(s.Items, func(i CalendarItem) bool { return i.ID == id })
	if i < 0 {
		return CalendarItem{}, false
	}
	return s.Items[i], true
}

func fetched(t *testing.T, u string) string {
	t.Helper()
	resp, err := http.Get(u)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != http.StatusOK {
		return resp.Status
	}
	return string(b)
}

func TestCalendar(t *testing.T) {
	useTrakt(t)
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		w, c := useCalendar(t, a)
		defer c.hush()
		jf, fn := fakeJellyfin(t), fakeFnOS(t)
		disk, second := t.TempDir(), t.TempDir()
		addServers(a, store.MountServer{ID: "fn", Name: "NAS", Protocol: vfs.Feiniu, Address: fn.URL, Username: "u", Password: "p"},
			store.MountServer{ID: "jf", Name: "Jelly", Protocol: "Jellyfin", Address: jf.URL, Username: "u", Password: "p"},
			store.MountServer{ID: "d2", Name: "Second disk", Protocol: "本地", Path: second})
		put := func(server, p string, m scrape.Meta) {
			if err := a.meta().store.Put(server+"|"+p, m); err != nil {
				t.Fatal(err)
			}
		}
		tv := func(source string, id, season, ep int) scrape.Meta {
			return scrape.Meta{Source: source, ID: id, Kind: "tv", Season: season, Episode: ep}
		}
		l1, l2 := touch(t, filepath.Join(disk, "Show - 13.mkv")), touch(t, filepath.Join(disk, "Show - 16.mkv"))
		put("local", l1, tv("tmdb", 7000, 1, 13))
		put("local", l2, tv("tmdb", 7000, 1, 16))
		put("local", touch(t, filepath.Join(disk, "Show - 02.mkv")), tv("tmdb", 7000, 1, 2)) // the first half
		put("local", filepath.Join(disk, "deleted.mkv"), tv("tmdb", 7000, 1, 18))
		put("removed", "smb://nas/a/Show - 19.mkv", tv("tmdb", 7000, 1, 19))
		s1 := touch(t, filepath.Join(second, "2nd", "17.mkv"))
		put("d2", s1, tv("bangumi", 900, 2, 17)) // counted on: the 5th
		// Watched here: the 1st to its end, the 4th for a third.
		_ = a.store.Update(func(st *store.State) {
			st.Watched = []string{store.MediaID(l1)}
			st.History = []store.HistoryEntry{{Path: l2, ServerID: "local", DurationSec: 1500, PositionSec: 500, PlayedAt: 1000}}
		})

		s := a.CalendarState()
		if !s.Loading || s.At != 0 || len(s.Items) != 0 || s.SignedIn {
			t.Fatalf("at first: %+v", s)
		}
		soon(t, "the week", func() bool { s = a.CalendarState(); return !s.Loading })
		it, ok := byID(s, 900)
		if !ok || it.Title != "节目&二 第二季" || it.Original != "ショー2" || it.Weekday != 3 || it.At != at("2026-12-30 15:00").UnixMilli() ||
			it.Ep != 12 || it.TmdbID != 7000 || !it.Have || it.Seen != 1 || it.Watching || it.Score != 7.5 || it.Doing != 900 {
			t.Fatalf("%+v", it)
		}
		if o, _ := byID(s, 901); o.Weekday != 5 || o.At != 0 || o.Ep != 0 || o.Have || o.TmdbID != 0 {
			t.Fatalf("%+v", o)
		}
		if fetched(t, it.CoverURL) != calJPEG || fetched(t, it.CoverURL) != calJPEG || w.called("/r/400/pic/cover/l/900.jpg") != 1 {
			t.Fatal("the cover")
		}
		if got := fetched(t, strings.Replace(it.CoverURL, "/900/", "/77/", 1)); !strings.HasPrefix(got, "404") {
			t.Fatal("a cover nobody knows: " + got)
		}
		a.CalendarState()
		if w.called("/calendar") != 1 || w.called("/v0/search/subjects?") != 1 || w.called("/v0/subjects/") != 0 || w.called("/tmdb/") != 0 {
			t.Fatalf("asked for: %q", w.calls)
		}

		// Opened.
		began := time.Now()
		show, err := a.CalendarShow(900)
		if err != nil {
			t.Fatal(err)
		}
		soon(t, "all of it", func() bool { show, _ = a.CalendarShow(900); return !show.Looking })
		t.Logf("opened in %v", time.Since(began))
		if len(show.Episodes) != 12 || len(show.Sources) != 4 {
			b, _ := json.MarshalIndent(show, "", " ")
			t.Fatalf("%d episodes, %d sources: %s", len(show.Episodes), len(show.Sources), b)
		}
		var order []string
		for _, x := range show.Sources {
			var eps []int
			for n := range x.Episodes {
				eps = append(eps, n)
			}
			slices.Sort(eps)
			order = append(order, fmt.Sprintf("%s %s %s%v", x.Key, x.Kind, x.SeriesID, eps))
		}
		if want := []string{"local local [1 4]", "jf server s1[1 2 3]", "fn server tv1[1 5]", "d2 local [5]"}; !slices.Equal(order, want) {
			t.Fatalf("%q", order)
		}
		first := show.Sources[0]
		if m := first.Episodes[1]; m.Path != l1 || m.ServerID != "local" || m.SizeBytes != 4 || !m.IsRealFile || first.PlayedAt != 1000 {
			t.Fatalf("%+v", m)
		}
		if m := show.Sources[1].Episodes[3]; m.RemoteID != "e15" || m.StreamURL == "" {
			t.Fatalf("%+v", m)
		}
		var seen []int
		for _, e := range show.Episodes {
			if e.Seen {
				seen = append(seen, e.Ep)
			}
			if want := map[int]float64{3: 0.5, 4: 500.0 / 1500}[e.Ep]; e.Progress != want {
				t.Errorf("episode %d: at %v, want %v", e.Ep, e.Progress, want)
			}
		}
		// The 1st here, the 2nd on Jellyfin, the 5th on the NAS.
		if !slices.Equal(seen, []int{1, 2, 5}) || show.Seen != 3 || !show.Have {
			t.Fatalf("seen %v, %d", seen, show.Seen)
		}
		e := show.Episodes[2]
		if e.Title != "第3话的标题" || e.Air != "2026-10-28" || e.Overview != "overview 15" || e.RuntimeMin != 24 || !strings.HasSuffix(e.StillURL, "/meta/still/w780/still00015.jpg") {
			t.Fatalf("%+v", e)
		}
		if show.Art.Overview != "TMDB的简介" || show.Art.BackdropURL == "" || show.Art.LogoURL == "" || len(show.Cast) != 1 || show.Airs != "2026-10-14" ||
			show.PosterURL != show.CoverURL || show.TmdbURL != "https://www.themoviedb.org/tv/7000" {
			t.Fatalf("%+v", show)
		}
		soon(t, "the calendar knows", func() bool { i, _ := byID(a.CalendarState(), 900); return i.Seen == 3 && i.Eps == 12 })

		// Signed in: what is watched there counts too.
		if _, err := a.BangumiSignIn("tok"); err == nil {
			t.Fatal("the stand-in has no /v0/me")
		}
		_ = writeJSONFile(filepath.Join(a.bgmDir(), "account.json"), bgmAccount{Token: "tok", User: "ann"})
		a.bgmSync(true)
		it, _ = byID(a.CalendarState(), 900)
		if !it.Watching || it.Seen != 3 || !a.CalendarState().SignedIn {
			t.Fatalf("%+v", it)
		}

		// A new start has all of it without asking anybody, and the servers'
		// shows from what is kept.
		asked := w.called("/")
		a.meta().store = scrape.NewStore(t.TempDir())
		c.mu.Lock()
		c.week, c.acc, c.texts = nil, nil, map[int]calText{}
		c.mu.Unlock()
		it, _ = byID(a.CalendarState(), 900)
		if !it.Have || !it.Watching || it.Seen != 3 || w.called("/") != asked {
			t.Fatalf("%+v, %d requests more", it, w.called("/")-asked)
		}
		// Servers removed: nothing to play.
		_ = a.store.Update(func(st *store.State) { st.Servers = nil })
		if it, _ = byID(a.CalendarState(), 900); it.Have {
			t.Fatal("still there")
		}
	})
}

// A server that accepts and never answers, and one more show without TMDB.
func TestCalendarSilentServer(t *testing.T) {
	wait, most := calShowWait, calShowMost
	calShowWait, calShowMost = 300*time.Millisecond, 900*time.Millisecond
	defer func() { calShowWait, calShowMost = wait, most }()
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		_, c := useCalendar(t, a)
		defer c.hush()
		stop := make(chan struct{})
		s := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { <-stop }))
		defer s.Close()
		defer close(stop)
		addServers(a, store.MountServer{ID: "off", Name: "Off", Protocol: "Emby", Address: s.URL, Username: "u", Password: "p"},
			store.MountServer{ID: "jf", Name: "Jelly", Protocol: "Jellyfin", Address: fakeJellyfin(t).URL, Username: "u", Password: "p"})
		began := time.Now()
		a.CalendarState()
		if d := time.Since(began); d > 200*time.Millisecond {
			t.Errorf("the state took %v", d)
		}
		soon(t, "the week", func() bool { return !a.CalendarState().Loading })
		began = time.Now()
		show, err := a.CalendarShow(900)
		if d := time.Since(began); err != nil || !show.Looking || len(show.Sources) != 1 || d > 700*time.Millisecond {
			t.Fatalf("%v after %v, looking %v, %d sources", err, d, show.Looking, len(show.Sources))
		}
		soon(t, "enough of waiting", func() bool { show, _ = a.CalendarShow(900); return !show.Looking })
		if d := time.Since(began); d > 1500*time.Millisecond || len(show.Sources) != 1 || show.Sources[0].Key != "jf" {
			t.Fatalf("after %v: %+v", d, show.Sources)
		}
	})
}

func TestCalendarArt(t *testing.T) {
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		w, c := useCalendar(t, a)
		defer c.hush()
		soon(t, "the week", func() bool { return !a.CalendarState().Loading })
		// 902 hangs at TMDB: the others come all the same.
		began := time.Now()
		got := a.CalendarArt([]int{902, 900, 901})
		if d := time.Since(began); d < calArtWait || d > calArtWait+time.Second || len(got) != 2 || got[0].ID != 900 || got[1].ID != 901 {
			t.Fatalf("after %v: %+v", d, got)
		}
		if got[0].Overview != "TMDB的简介" || got[0].BackdropURL == "" || got[1].Overview != "Bangumi的简介" || !slices.Equal(got[1].Genres, []string{"恋爱"}) || got[1].BackdropURL != "" {
			t.Fatalf("%+v", got)
		}
		close(w.slow)
		soon(t, "the slow one", func() bool { return len(a.CalendarArt([]int{902})) == 1 })
		n := w.called("/")
		began = time.Now()
		if got = a.CalendarArt([]int{900, 901, 902}); len(got) != 3 || w.called("/") != n || time.Since(began) > 300*time.Millisecond {
			t.Fatalf("%d, %d requests, %v", len(got), w.called("/")-n, time.Since(began))
		}
		if got := a.CalendarArt(nil); got == nil || len(got) != 0 {
			t.Fatal("null for none")
		}
	})
}

// Nothing can be reached.
func TestCalendarOffline(t *testing.T) {
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		w, c := useCalendar(t, a)
		defer c.hush()
		close(w.slow)
		w.mu.Lock()
		w.down = true
		w.mu.Unlock()
		var s CalendarState
		soon(t, "giving up", func() bool { s = a.CalendarState(); return !s.Loading })
		if s.Error == "" || s.Items == nil || s.At != 0 {
			t.Fatalf("%+v", s)
		}
		a.CalendarState()
		if w.called("/calendar") > 2 {
			t.Fatal("asked again at once")
		}
		if _, err := a.CalendarShow(900); err == nil {
			t.Fatal("a show nobody knows")
		}
		// With a week from before, it stays, and its shows open.
		c.save(filepath.Join(c.dir, "week.json"), calWeek{At: at("2026-12-21 05:00").UnixMilli(), Shows: []bangumi.Show{{ID: 900, Name: "ショー2", NameCN: "节目二", Weekday: 3}}})
		c.mu.Lock()
		c.week = nil
		c.mu.Unlock()
		file := touch(t, filepath.Join(t.TempDir(), "Show - 14.mkv"))
		_ = a.meta().store.Put("local|"+file, scrape.Meta{Source: "tmdb", ID: 7000, Kind: "tv", Season: 1, Episode: 14})
		if s = a.CalendarState(); len(s.Items) != 1 || !s.Items[0].Have {
			t.Fatalf("%+v", s)
		}
		show, err := a.CalendarShow(900)
		if err != nil || len(show.Sources) != 1 || len(show.Episodes) != 1 || show.Episodes[0].Ep != 2 || show.Sources[0].Episodes[2].Path != file {
			t.Fatalf("%v: %+v", err, show)
		}
		if err := os.Remove(file); err != nil {
			t.Fatal(err)
		}
		c.lookForFiles()
		if it, _ := byID(a.CalendarState(), 900); it.Have {
			t.Fatal("a deleted file counts")
		}
	})
}

// How long the calls take with 10,000 matches, 60 shows of them this week's.
func TestCalendarManyMatches(t *testing.T) {
	if os.Getenv("MPG_CALTIME") == "" {
		t.Skip("MPG_CALTIME not set")
	}
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		_, c := useCalendar(t, a)
		defer c.hush()
		dir := t.TempDir()
		// The index as an earlier run left it, written at once.
		idx := map[string]any{}
		_ = os.MkdirAll(filepath.Join(dir, "items"), 0o755)
		var lib []vfs.MediaItem
		var shows []bangumi.Show
		for i := range 10000 {
			subject := 100000 + i/12
			p := fmt.Sprintf(`smb://nas/anime/show %d/show - %02d.mkv`, i/12, i%12+1)
			f := fmt.Sprintf("%d.json", i)
			idx["nas|"+p] = map[string]any{"file": f, "source": "bangumi", "kind": "tv", "id": subject}
			b, _ := json.Marshal(scrape.Meta{Source: "bangumi", ID: subject, Kind: "tv", Season: 1, Episode: i%12 + 1, Title: "A show with a name", Overview: strings.Repeat("词", 200)})
			_ = os.WriteFile(filepath.Join(dir, "items", f), b, 0o644)
			lib = append(lib, vfs.BuildMediaItemFromPath(p, filepath.Base(p), 1<<30, "nas", "", a.gateway.BaseURL+"/stream/smb/nas?path="+url.QueryEscape(p), false))
			if i%12 == 0 && len(shows) < 114 {
				id := subject
				if len(shows) >= 60 {
					id += 500000
				}
				shows = append(shows, bangumi.Show{ID: id, Name: "番組", NameCN: "节目", Weekday: 1 + len(shows)%7, Cover: "http://lain.bgm.tv/pic/x.jpg"})
			}
		}
		b, _ := json.Marshal(map[string]any{"version": 2, "items": idx})
		_ = os.WriteFile(filepath.Join(dir, "index.json"), b, 0o644)
		a.meta().store = scrape.NewStore(dir)
		addServers(a, store.MountServer{ID: "nas", Name: "NAS", Protocol: "SMB", Host: "127.0.0.1", Port: 1, Path: "anime"})
		a.writeLibraryCache(a.store.AccountDir(), lib, nil)
		c.save(filepath.Join(c.dir, "week.json"), calWeek{At: at("2026-12-28 04:00").UnixMilli(), Shows: shows})
		took := func(what string, f func()) {
			began := time.Now()
			f()
			t.Logf("%s: %v", what, time.Since(began).Round(100*time.Microsecond))
		}
		have := 0
		took("the first CalendarState", func() {
			for _, i := range a.CalendarState().Items {
				if i.Have {
					have++
				}
			}
		})
		took("the next one", func() { a.CalendarState() })
		took("CalendarShow, all of it", func() {
			s, _ := a.CalendarShow(100000)
			if len(s.Sources) != 1 || len(s.Sources[0].Episodes) != 12 || s.Sources[0].Episodes[1].SizeBytes == 0 {
				t.Errorf("%+v", s.Sources)
			}
		})
		took("the library cache alone", func() { a.GetCachedLibrary() })
		if have != 60 {
			t.Errorf("%d to play", have)
		}
		for _, f := range []string{filepath.Join(c.dir, "week.json"), libraryCachePath(a.store.AccountDir())} {
			fi, _ := os.Stat(f)
			t.Logf("%s: %d bytes", filepath.Base(f), fi.Size())
		}
	})
}

func gzipped(t *testing.T, s string) []byte {
	t.Helper()
	var b bytes.Buffer
	z := gzip.NewWriter(&b)
	if _, err := z.Write([]byte(s)); err != nil {
		t.Fatal(err)
	}
	_ = z.Close()
	return b.Bytes()
}
