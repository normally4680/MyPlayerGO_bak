package vfs

import (
	"context"
	"errors"
	"fmt"
	"math"
	"math/rand/v2"
	"net/http"
	"net/url"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// The 飞牛影视 side of the media-server pages: the same answers as the other
// servers' (MSHome, MSItem, ItemDetail…).

/* ---------- Items ---------- */

var fnTypes = map[string]string{"Movie": "Movie", "TV": "Series", "Season": "Season", "Episode": "Episode", "Video": "Video", "Directory": "Folder"}

// fnWireTypes are the server's names of our types, unknown ones left out.
func fnWireTypes(types []string) []string {
	var out []string
	for _, t := range types {
		for wire, ours := range fnTypes {
			if ours == t && !slices.Contains(out, wire) {
				out = append(out, wire)
			}
		}
	}
	return out
}

var fnNames sync.Map // server|item -> name, for breadcrumbs

func fnKey2(srv store.MountServer, id string) string { return srv.ID + "|" + id }

// fnImage is one of the server's pictures through the gateway, which holds
// the token.
func fnImage(gw string, srv store.MountServer, p fnText, w int) string {
	s := strings.TrimSpace(string(p))
	if s == "" || isHTTP(s) {
		return s
	}
	return fmt.Sprintf("%s/proxy/image/%s/feiniu?p=%s&w=%d", gw, url.PathEscape(srv.ID), url.QueryEscape(s), w)
}

func (it fnItem) poster() fnText {
	return fnText(firstNonEmptyStr(string(it.Poster), string(it.Posters), string(it.PosterList)))
}

// still is an episode's own picture: its lists have it as the poster.
func (it fnItem) still() fnText {
	return fnText(firstNonEmptyStr(string(it.Still), string(it.poster())))
}

func (it fnItem) date() string {
	for _, d := range []string{it.ReleaseDate, it.AirDate, it.FirstAirDate} {
		if d != "" {
			return d
		}
	}
	return ""
}

func (it fnItem) year() int {
	if d := it.date(); len(d) >= 4 {
		y, _ := strconv.Atoi(d[:4])
		return y
	}
	return 0
}

func (it fnItem) seconds() int {
	if it.Duration > 0 {
		return int(it.Duration)
	}
	return int(it.Runtime) * 60
}

// position is where it was left; the lists call it ts, an item's page
// watched_ts.
func (it fnItem) position() int {
	for _, p := range []pxInt{it.Position, it.WatchedAt} {
		if n := it.seconds(); p > 0 && (n == 0 || int(p) < n) {
			return int(p)
		}
	}
	return 0
}

func (it fnItem) played() bool { return it.Watched > 0 || it.IsWatched > 0 }

func (it fnItem) playable() bool {
	return it.Type == "Movie" || it.Type == "Episode" || it.Type == "Video"
}

func (it fnItem) label() string { return episodeLabel(int(it.Season), int(it.Episode), it.FileName, it.Title) }

func (it fnItem) name() string {
	switch {
	case it.Title != "":
		return it.Title
	case it.FileName != "":
		return cutExt(fileName(it.FileName))
	case it.Type == "Episode":
		return it.label()
	}
	return it.TVTitle
}

func fnStatus(s string) string {
	switch strings.ToLower(s) {
	case "returning series", "continuing", "in production":
		return "Continuing"
	case "ended", "canceled", "cancelled":
		return "Ended"
	}
	return ""
}

// fnVersionName is the name a version's file goes by. Of a disc the server
// sends the main film as a transport stream, not the disc.
func fnVersionName(name string) string {
	switch l := strings.ToLower(name); {
	case strings.HasSuffix(l, ".iso"), strings.HasSuffix(l, ".mpls"), strings.HasSuffix(l, ".bdmv"):
		return cutExt(name) + ".m2ts"
	}
	return name
}

func fnToMedia(srv store.MountServer, it fnItem, ms MSItem) MediaItem {
	file := fnVersionName(fileName(it.FileName))
	src := file
	if src == "" {
		src = ms.Name + ".mkv"
	}
	m := BuildMediaItemFromPath(src, ms.Name, 0, srv.ID, "", fnStreamAddr(srv, it.GUID, ""), false)
	m.ID = srv.ID + "-" + it.GUID
	m.RemoteID = it.GUID
	m.Title, m.OriginalTitle, m.Year = ms.Name, ms.OriginalTitle, ms.Year
	m.Kind = "movie"
	if ms.Type == "Episode" {
		m.Kind, m.EpisodeLabel, m.OriginalTitle = "series", ms.EpisodeLabel, ms.SeriesName
	}
	// What the server told, not what the name suggests.
	if file == "" {
		m.Container = "FILE"
	}
	m.VideoCodec, m.AudioCodec, m.Resolution, m.HasBlurayMenu = "", "", "", false
	if r := it.Stream.Resolutions; len(r) > 0 {
		m.Resolution = strings.ToUpper(r[0])
	}
	if a := it.Stream.Audio; len(a) > 0 {
		m.AudioCodec = a[0]
	}
	if r := it.Stream.Range; len(r) > 0 {
		m.HdrFormat, m.Gamut = fnRange(r[0])
	}
	m.DurationSec = ms.RuntimeSec
	if ms.RuntimeSec > 0 {
		m.Progress = float64(ms.PositionSec) / float64(ms.RuntimeSec)
	}
	m.Watched = ms.Played
	m.PosterURL = ms.PosterURL
	m.BackdropURL = firstNonEmptyStr(ms.ThumbURL, ms.BackdropURL)
	return m
}

// fnRange is a colour range in the library's words, and its gamut.
func fnRange(s string) (hdr, gamut string) {
	l := strings.ToLower(strings.NewReplacer(" ", "", "_", "").Replace(s))
	switch {
	case strings.Contains(l, "dolby"), l == "dv", l == "dovi":
		return "DV", "BT.2020"
	case strings.Contains(l, "hdr10+"), strings.Contains(l, "hdr10plus"):
		return "HDR10+", "BT.2020"
	case strings.Contains(l, "hlg"):
		return "HLG", "BT.2020"
	case strings.Contains(l, "hdr"), strings.Contains(l, "pq"):
		return "HDR10", "BT.2020"
	}
	return "SDR", "Rec.709"
}

// fnShow is the show an episode or a season is of.
type fnShow struct {
	show   fnItem
	season fnItem
}

// fnShowOf looks up the show of an item by its parent: an episode's is its
// season, a season's the show.
func fnShowOf(srv store.MountServer, it fnItem) fnShow {
	var s fnShow
	if it.ParentGUID == "" || it.Type != "Episode" && it.Type != "Season" {
		return s
	}
	up, err := fnItemKept(srv, it.ParentGUID)
	if err != nil {
		return s
	}
	if up.Type == "Season" {
		s.season = up
		if up, err = fnItemKept(srv, up.ParentGUID); err != nil {
			return s
		}
	}
	if up.Type == "TV" {
		s.show = up
	}
	return s
}

// fnToMS is an item as the pages show it. of: the show of an episode or a
// season, when it is known.
func fnToMS(srv store.MountServer, gw string, it fnItem, of fnShow) MSItem {
	ms := MSItem{
		ID: it.GUID, ServerID: srv.ID, Type: fnTypes[it.Type], Name: it.name(), Year: it.year(), Overview: strings.TrimSpace(it.Overview),
		Genres: []string{}, Rating: float64(it.Rating), OfficialRating: string(it.ContentRating), RuntimeSec: it.seconds(),
		PositionSec: it.position(), Played: it.played(), Favorite: it.Favorite > 0,
	}
	if it.OriginalTitle != it.Title {
		ms.OriginalTitle = it.OriginalTitle
	}
	if d := it.date(); len(d) >= 10 {
		ms.PremiereDate = d[:10]
	}
	for _, g := range it.Genres {
		if _, err := strconv.Atoi(g); err != nil {
			ms.Genres = append(ms.Genres, g)
		}
	}
	ms.PosterURL = fnImage(gw, srv, it.poster(), 480)
	ms.BackdropURL = fnImage(gw, srv, it.Backdrops, 1920)
	ms.ThumbURL = fnImage(gw, srv, it.Backdrops, 720)
	ms.LogoURL = fnImage(gw, srv, it.Logos, 800)
	switch it.Type {
	case "TV":
		ms.ChildCount, ms.EpisodeCount, ms.Status = int(it.Seasons), int(it.Episodes), fnStatus(string(it.Status))
	case "Season":
		ms.SeriesID, ms.SeriesName = firstNonEmptyStr(of.show.GUID, it.ParentGUID), firstNonEmptyStr(it.TVTitle, of.show.Title)
		ms.Index, ms.ChildCount, ms.EpisodeCount = int(it.Season), int(it.Episodes), int(it.Episodes)
	case "Episode":
		ms.SeriesID, ms.SeriesName = of.show.GUID, firstNonEmptyStr(it.TVTitle, of.show.Title)
		ms.SeasonID, ms.SeasonName = it.ParentGUID, firstNonEmptyStr(it.ParentTitle, of.season.Title)
		ms.Index, ms.ParentIndex, ms.EpisodeLabel = int(it.Episode), int(it.Season), it.label()
		ms.ThumbURL = fnImage(gw, srv, it.still(), 720)
		ms.PosterURL = ""
	}
	if it.Type == "Season" || it.Type == "Episode" {
		up := func(w int, ps ...fnText) string {
			for _, p := range ps {
				if p != "" {
					return fnImage(gw, srv, p, w)
				}
			}
			return ""
		}
		if ms.PosterURL == "" {
			ms.PosterURL = up(480, of.show.poster(), of.season.poster())
		}
		if ms.BackdropURL == "" {
			ms.BackdropURL = up(1920, of.show.Backdrops)
		}
		if ms.ThumbURL == "" {
			ms.ThumbURL = up(720, of.show.Backdrops)
		}
		if ms.LogoURL == "" {
			ms.LogoURL = up(800, of.show.Logos)
		}
		if ms.OfficialRating == "" {
			ms.OfficialRating = string(of.show.ContentRating)
		}
	}
	if it.playable() {
		m := fnToMedia(srv, it, ms)
		ms.Media = &m
	}
	fnNames.Store(fnKey2(srv, ms.ID), ms.Name)
	ms.markAdult()
	return ms
}

// fnToMSAll converts a list; whole looks up what a list leaves out: the show
// of an episode, a film's wide picture.
func fnToMSAll(srv store.MountServer, gw string, list []fnItem, whole bool) []MSItem {
	out := make([]MSItem, len(list))
	if len(list) > 1 {
		fnShowOf(srv, list[0]) // looked up once for a season's episodes
	}
	eachAtOnce(len(list), func(i int) {
		it := list[i]
		var of fnShow
		switch {
		case it.Type == "Episode" || it.Type == "Season":
			of = fnShowOf(srv, it)
		case whole && it.Backdrops == "" && it.Type != "Directory":
			if full, err := fnItemKept(srv, it.GUID); err == nil {
				it.Backdrops, it.Logos = full.Backdrops, full.Logos
			}
		}
		out[i] = fnToMS(srv, gw, it, of)
	})
	return out
}

func fnItemOf(srv store.MountServer, id string) (fnItem, error) {
	var it fnItem
	if id == "" {
		return it, &UserError{Message: i18n.T("vfs.err.pathNotFound"), missing: true}
	}
	err := fnGet(srv, "/item/"+url.PathEscape(id), nil, &it)
	if err == nil && it.GUID == "" {
		it.GUID = id
	}
	return it, err
}

var fnKept = struct {
	sync.Mutex
	m map[string]fnKeptItem
}{m: map[string]fnKeptItem{}}

type fnKeptItem struct {
	it fnItem
	at time.Time
}

// fnItemKept is an item as it was in the last minutes: for its names and
// pictures, not for what was watched.
func fnItemKept(srv store.MountServer, id string) (fnItem, error) {
	key := mbKey(srv) + "\x00" + id
	fnKept.Lock()
	k, ok := fnKept.m[key]
	fnKept.Unlock()
	if ok && time.Since(k.at) < 10*time.Minute {
		return k.it, nil
	}
	it, err := fnItemOf(srv, id)
	if err != nil {
		return it, err
	}
	fnKept.Lock()
	if len(fnKept.m) > 2000 {
		clear(fnKept.m)
	}
	fnKept.m[key] = fnKeptItem{it, time.Now()}
	fnKept.Unlock()
	return it, nil
}

/* ---------- Libraries ---------- */

type fnKeptLibraries struct {
	list []fnLibrary
	at   time.Time
}

var fnLibraries sync.Map // mbKey -> fnKeptLibraries

// fnLibraryList is the server's libraries, kept for a minute. Live channels
// (IPTV) are none of films.
func fnLibraryList(srv store.MountServer) ([]fnLibrary, error) {
	key := mbKey(srv)
	if v, ok := fnLibraries.Load(key); ok && time.Since(v.(fnKeptLibraries).at) < time.Minute {
		return v.(fnKeptLibraries).list, nil
	}
	var all []fnLibrary
	if err := fnGet(srv, "/mediadb/list", nil, &all); err != nil {
		return nil, err
	}
	list := slices.DeleteFunc(all, func(l fnLibrary) bool { return l.GUID == "" || strings.EqualFold(l.Category, "IPTV") })
	fnLibraries.Store(key, fnKeptLibraries{list, time.Now()})
	return list, nil
}

func fnFindLibrary(srv store.MountServer, id string) (fnLibrary, bool, error) {
	list, err := fnLibraryList(srv)
	for _, l := range list {
		if l.GUID == id {
			return l, true, nil
		}
	}
	return fnLibrary{}, false, err
}

func fnView(srv store.MountServer, gw string, l fnLibrary) MSItem {
	it := MSItem{ID: l.GUID, ServerID: srv.ID, Type: "CollectionFolder", Name: l.Title, Genres: []string{}}
	switch l.Category {
	case "Movie":
		it.CollectionType = "movies"
	case "TV":
		it.CollectionType = "tvshows"
	case "Others":
		it.CollectionType = "homevideos"
	default:
		it.CollectionType = "mixed"
	}
	p := l.Poster
	if p == "" && len(l.Posters) > 0 {
		p = fnText(l.Posters[0])
	}
	it.PosterURL = fnImage(gw, srv, p, 720)
	it.ThumbURL = it.PosterURL
	fnNames.Store(fnKey2(srv, it.ID), it.Name)
	return it
}

/* ---------- Lists ---------- */

// fnQuery is a question for one of the server's lists.
type fnQuery struct {
	favorites bool // among the favourites
	library   string
	folder    string
	types     []string // the server's
	genre     int
	watched   string // "1", "0", or "" for both
	sort      string
	asc       bool
}

const fnPageMost = 500 // the server's own default

func (q fnQuery) page(srv store.MountServer, page, size int) (fnList, error) {
	tags := map[string]any{"type": q.types}
	if q.genre > 0 {
		tags["genres"] = q.genre
	}
	if q.watched != "" {
		tags["watched"] = q.watched
	}
	body := map[string]any{"exclude_grouped_video": 1, "sort_type": "DESC", "sort_column": firstNonEmptyStr(q.sort, "create_time"), "page": page, "page_size": size, "tags": tags}
	if q.asc {
		body["sort_type"] = "ASC"
	}
	if q.library != "" {
		body["ancestor_guid"] = q.library
	}
	if q.folder != "" {
		body["parent_guid"], body["exclude_grouped_video"] = q.folder, 0
	}
	path := "/item/list"
	if q.favorites {
		path = "/favorite/list"
	}
	var out fnList
	if err := fnPost(srv, path, body, &out); err != nil {
		return out, err
	}
	// Nothing the question didn't ask for, whatever the server makes of it.
	out.List = slices.DeleteFunc(out.List, func(it fnItem) bool {
		return it.GUID == "" || fnTypes[it.Type] == "" || len(q.types) > 0 && !slices.Contains(q.types, it.Type)
	})
	out.Total = max(out.Total, pxInt(len(out.List)))
	return out, nil
}

// span is limit items from start on. The server counts in pages.
func (q fnQuery) span(srv store.MountServer, start, limit int) ([]fnItem, int, error) {
	var out []fnItem
	total := 0
	for p, skip := start/limit+1, start%limit; len(out) < limit; p, skip = p+1, 0 {
		l, err := q.page(srv, p, limit)
		if err != nil {
			return nil, 0, err
		}
		total = int(l.Total)
		if skip < len(l.List) {
			out = append(out, l.List[skip:]...)
		}
		if p*limit >= total || len(l.List) == 0 {
			if len(out) <= limit {
				total = start + len(out) // the end: what was left out doesn't count
			}
			break
		}
		if start%limit == 0 {
			break
		}
	}
	return out[:min(len(out), limit)], total, nil
}

// walk hands over all there is, until more says it is enough. A folder comes
// whole, whichever page is asked for: what was there already ends it too.
func (q fnQuery) walk(srv store.MountServer, more func(fnItem) bool) error {
	seen := map[string]bool{}
	for p := 1; p <= 100; p++ {
		l, err := q.page(srv, p, fnPageMost)
		if err != nil {
			return err
		}
		fresh := 0
		for _, it := range l.List {
			if seen[it.GUID] {
				continue
			}
			seen[it.GUID] = true
			fresh++
			if !more(it) {
				return nil
			}
		}
		if fresh == 0 || p*fnPageMost >= int(l.Total) {
			return nil
		}
	}
	return nil
}

func (q fnQuery) all(srv store.MountServer) ([]fnItem, error) {
	var out []fnItem
	err := q.walk(srv, func(it fnItem) bool { out = append(out, it); return true })
	return out, err
}

/* ---------- Genres ---------- */

type fnKeptGenres struct {
	byID map[int]string
	at   time.Time
}

var fnGenreNames sync.Map // mbKey + language -> fnKeptGenres

// fnGenreMap is the genres by their numbers, in lang.
func fnGenreMap(srv store.MountServer, lang string) map[int]string {
	key := mbKey(srv) + "\x00" + lang
	if v, ok := fnGenreNames.Load(key); ok && time.Since(v.(fnKeptGenres).at) < 30*time.Minute {
		return v.(fnKeptGenres).byID
	}
	var list []struct {
		ID    pxInt `json:"id"`
		Value pxStr `json:"value"`
	}
	if fnGet(srv, "/tag/genres", map[string]string{"lan": lang}, &list) != nil {
		return nil
	}
	m := map[int]string{}
	for _, g := range list {
		if g.ID > 0 && g.Value != "" {
			m[int(g.ID)] = string(g.Value)
		}
	}
	fnGenreNames.Store(key, fnKeptGenres{m, time.Now()})
	return m
}

// fnGenreID is a genre's number. The lists name it in the library's
// language, which may not be the app's.
func fnGenreID(srv store.MountServer, name string) int {
	for _, lang := range []string{i18n.Lang(), "zh-CN", "en-US"} {
		for id, n := range fnGenreMap(srv, lang) {
			if strings.EqualFold(n, name) {
				return id
			}
		}
	}
	return 0
}

func fnGenres(srv store.MountServer, parentID string) ([]string, error) {
	out := []string{}
	q := map[string]string{"is_favorite": "0"}
	if parentID != "" {
		_, library, err := fnFindLibrary(srv, parentID)
		if err != nil {
			return out, err
		}
		if library {
			q["ancestor_guid"] = parentID
		} else {
			q["parent_guid"] = parentID
		}
	}
	var tags struct {
		Genres []pxInt `json:"genres"`
	}
	if err := fnGet(srv, "/tag/list", q, &tags); err != nil {
		return out, err
	}
	names := fnGenreMap(srv, i18n.Lang())
	for _, id := range tags.Genres {
		if n := names[int(id)]; n != "" && !slices.Contains(out, n) {
			out = append(out, n)
		}
	}
	sort.Strings(out)
	return out, nil
}

/* ---------- Home ---------- */

// fnContinue is what was played last, split into what was started and what
// comes next.
func fnContinue(srv store.MountServer, gw string) (resume, next []MSItem, err error) {
	var list []fnItem
	if err := fnGet(srv, "/play/list", nil, &list); err != nil {
		return nil, nil, err
	}
	list = slices.DeleteFunc(list, func(it fnItem) bool { return it.GUID == "" || !it.playable() })
	for _, it := range fnToMSAll(srv, gw, list, true) {
		switch {
		case it.PositionSec > 0 && !it.Played:
			resume = append(resume, it)
		case it.Type == "Episode" && !it.Played:
			next = append(next, it)
		}
	}
	return resume, next, nil
}

func fnMSUser(srv store.MountServer) MSUser {
	u := MSUser{Name: srv.Username}
	var r fnUser
	if fnGet(srv, "/user/info", nil, &r) == nil {
		u.ID, u.Name, u.IsAdmin = r.GUID, firstNonEmptyStr(r.Username, u.Name), r.IsAdmin > 0
	}
	return u
}

// fnShelfTypes is what a library shows at its top.
var fnShelfTypes = []string{"Movie", "TV", "Directory", "Video"}

func fnHome(srv store.MountServer, gw string) (MSHome, error) {
	home := MSHome{ServerID: srv.ID, ServerName: srv.Name, Product: Feiniu, Latest: []MSShelf{}, Pending: []string{}}
	libs, err := fnLibraryList(srv)
	for _, l := range libs {
		home.Views = append(home.Views, fnView(srv, gw, l))
	}
	shelves := make([]MSShelf, len(libs))
	if err == nil {
		// Each fills its own field.
		var wg sync.WaitGroup
		wg.Go(func() { home.User = fnMSUser(srv) })
		wg.Go(func() { home.Resume, home.NextUp, _ = fnContinue(srv, gw) })
		wg.Go(func() {
			l, _ := fnQuery{favorites: true, types: []string{"Movie", "TV", "Episode"}}.page(srv, 1, 24)
			home.Favorites = fnToMSAll(srv, gw, l.List, false)
		})
		wg.Go(func() {
			l, _ := fnQuery{types: []string{"Movie", "TV"}}.page(srv, 1, 30)
			rand.Shuffle(len(l.List), func(i, j int) { l.List[i], l.List[j] = l.List[j], l.List[i] })
			for _, it := range fnToMSAll(srv, gw, l.List[:min(len(l.List), 12)], true) {
				if it.BackdropURL != "" && len(home.Featured) < 8 {
					home.Featured = append(home.Featured, it)
				}
			}
		})
		wg.Go(func() {
			eachAtOnce(len(libs), func(i int) {
				if l, err := (fnQuery{library: libs[i].GUID, types: fnShelfTypes}).page(srv, 1, 20); err == nil {
					home.Views[i].ItemCount = int(l.Total)
					shelves[i] = MSShelf{View: home.Views[i], Items: fnToMSAll(srv, gw, l.List, false)}
				}
			})
		})
		wg.Wait()
	}
	for _, sh := range shelves {
		if len(sh.Items) > 0 {
			home.Latest = append(home.Latest, sh)
		}
	}
	home.Views = nonNil(home.Views)
	home.Resume = nonNil(home.Resume)
	home.NextUp = nonNil(home.NextUp)
	home.Featured = nonNil(home.Featured)
	home.Favorites = nonNil(home.Favorites)
	return home, err
}

func fnCounts(srv store.MountServer) (MSCounts, error) {
	var sum map[string]pxInt
	err := fnGet(srv, "/mediadb/sum", nil, &sum)
	return MSCounts{Movies: int(sum["movie"]), Series: int(sum["tv"])}, err
}

/* ---------- Queries ---------- */

// fnSorts are the orders the server knows. The pages offer no others.
var fnSorts = map[string]string{"name": "sort_title", "added": "create_time", "premiere": "release_date", "rating": "vote_average"}

func fnItems(srv store.MountServer, gw string, mq MSQuery) (MSPage, error) {
	limit := mq.Limit
	if limit <= 0 || limit > fnPageMost {
		limit = 120
	}
	start := max(0, mq.Start)
	none := MSPage{Items: []MSItem{}}
	cut := func(all []fnItem) MSPage {
		p := MSPage{Items: []MSItem{}, Total: len(all)}
		if start < len(all) {
			p.Items = fnToMSAll(srv, gw, all[start:min(len(all), start+limit)], false)
		}
		return p
	}
	want := fnWireTypes(mq.Types)
	wanted := func(it fnItem) bool {
		return it.GUID != "" && fnTypes[it.Type] != "" && (len(want) == 0 || slices.Contains(want, it.Type))
	}
	if len(mq.StudioIDs) > 0 || len(mq.Tags) > 0 || len(mq.Types) > 0 && len(want) == 0 {
		return none, nil // the server has none of these
	}
	switch {
	case slices.Contains(mq.Filters, "resumable"):
		resume, _, err := fnContinue(srv, gw)
		if start >= len(resume) {
			return MSPage{Items: []MSItem{}, Total: len(resume)}, err
		}
		return MSPage{Items: resume[start:min(len(resume), start+limit)], Total: len(resume)}, err
	case mq.Search != "":
		var list []fnItem
		if err := fnGet(srv, "/search/list", map[string]string{"q": mq.Search}, &list); err != nil {
			return none, err
		}
		return cut(slices.DeleteFunc(list, func(it fnItem) bool {
			return !wanted(it) || mq.ParentID != "" && it.AncestorGUID != mq.ParentID
		})), nil
	case len(mq.PersonIDs) > 0:
		list, err := fnWorks(srv, mq.PersonIDs[0])
		if err != nil {
			return none, err
		}
		return cut(slices.DeleteFunc(list, func(it fnItem) bool { return !wanted(it) })), nil
	}

	q := fnQuery{types: want, sort: fnSorts[mq.SortBy], asc: mq.SortOrder != "desc"}
	for _, f := range mq.Filters {
		switch f {
		case "favorite":
			q.favorites = true
		case "played":
			q.watched = "1"
		case "unplayed":
			q.watched = "0"
		}
	}
	if len(mq.Genres) > 0 {
		if q.genre = fnGenreID(srv, mq.Genres[0]); q.genre == 0 {
			return none, nil
		}
	}
	if mq.ParentID != "" {
		_, library, err := fnFindLibrary(srv, mq.ParentID)
		if err != nil {
			return none, err
		}
		if !library {
			list, err := fnChildren(srv, mq.ParentID, q)
			return cut(list), err
		}
		// What the server couldn't match lies in a library as folders and
		// loose videos.
		q.library, q.types = mq.ParentID, fnShelfTypes
	}
	if len(q.types) == 0 {
		q.types = fnShelfTypes
	}
	if len(mq.Years) > 0 {
		// It filters by decade only: the newest first, until they are older.
		q.sort, q.asc = "release_date", false
		oldest := slices.Min(mq.Years)
		var list []fnItem
		err := q.walk(srv, func(it fnItem) bool {
			y := it.year()
			if slices.Contains(mq.Years, y) {
				list = append(list, it)
			}
			return y == 0 || y >= oldest
		})
		return cut(list), err
	}
	list, total, err := q.span(srv, start, limit)
	if err != nil {
		return none, err
	}
	return MSPage{Items: fnToMSAll(srv, gw, list, false), Total: total}, nil
}

// fnChildren is what a folder, a show or a season holds.
func fnChildren(srv store.MountServer, id string, q fnQuery) ([]fnItem, error) {
	it, err := fnItemKept(srv, id)
	switch {
	case err == nil && it.Type == "TV":
		return fnSeasonList(srv, id)
	case err == nil && it.Type == "Season":
		return fnEpisodeList(srv, id)
	}
	q.folder, q.library, q.types = id, "", fnShelfTypes
	return q.all(srv)
}

// fnWorks is what someone took part in, the newest first.
func fnWorks(srv store.MountServer, person string) ([]fnItem, error) {
	jobs := []string{"Actor", "Director", "Screenplay", "Producer"}
	lists := make([]fnList, len(jobs))
	errs := make([]error, len(jobs))
	eachAtOnce(len(jobs), func(i int) {
		errs[i] = fnPost(srv, "/person/item/list", map[string]any{"person_guid": person, "job": jobs[i], "page": 1, "page_size": 200, "sort_column": "update_time", "sort_type": "DESC"}, &lists[i])
	})
	var out []fnItem
	seen := map[string]bool{}
	for _, l := range lists {
		for _, it := range l.List {
			if !seen[it.GUID] {
				seen[it.GUID] = true
				out = append(out, it)
			}
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].date() > out[j].date() })
	if len(out) == 0 {
		return nil, errors.Join(errs...)
	}
	return out, nil
}

/* ---------- Shows ---------- */

func fnSeasonList(srv store.MountServer, showID string) ([]fnItem, error) {
	var list []fnItem
	if err := fnGet(srv, "/season/list/"+url.PathEscape(showID), nil, &list); err != nil {
		return nil, err
	}
	list = slices.DeleteFunc(list, func(it fnItem) bool { return it.GUID == "" })
	for i := range list {
		list[i].Type = "Season"
		list[i].ParentGUID = firstNonEmptyStr(list[i].ParentGUID, showID)
	}
	return list, nil
}

func fnEpisodeList(srv store.MountServer, seasonID string) ([]fnItem, error) {
	var list []fnItem
	if err := fnGet(srv, "/episode/list/"+url.PathEscape(seasonID), nil, &list); err != nil {
		return nil, err
	}
	list = slices.DeleteFunc(list, func(it fnItem) bool { return it.GUID == "" })
	for i := range list {
		list[i].Type = "Episode"
		list[i].ParentGUID = firstNonEmptyStr(list[i].ParentGUID, seasonID)
	}
	sort.SliceStable(list, func(i, j int) bool { return list[i].Episode < list[j].Episode })
	return list, nil
}

// fnAllEpisodes is every episode of a show, season by season, the specials
// (season 0) last.
func fnAllEpisodes(srv store.MountServer, showID string) ([]fnItem, error) {
	seasons, err := fnSeasonList(srv, showID)
	if err != nil {
		return nil, err
	}
	sort.SliceStable(seasons, func(i, j int) bool {
		a, b := seasons[i].Season, seasons[j].Season
		return a != b && a != 0 && (b == 0 || a < b)
	})
	lists := make([][]fnItem, len(seasons))
	errs := make([]error, len(seasons))
	eachAtOnce(len(seasons), func(i int) { lists[i], errs[i] = fnEpisodeList(srv, seasons[i].GUID) })
	if err := errors.Join(errs...); err != nil {
		return nil, Humanize(err, 0)
	}
	return slices.Concat(lists...), nil
}

func fnSeasons(srv store.MountServer, gw, showID string) ([]MSItem, error) {
	list, err := fnSeasonList(srv, showID)
	return fnToMSAll(srv, gw, list, false), err
}

func fnEpisodes(srv store.MountServer, gw, showID, seasonID string) ([]MSItem, error) {
	var list []fnItem
	var err error
	if seasonID != "" {
		list, err = fnEpisodeList(srv, seasonID)
	} else {
		list, err = fnAllEpisodes(srv, showID)
	}
	return fnToMSAll(srv, gw, list, false), err
}

// fnNextUp is the episode to go on with: the server's own answer, else one
// half watched or the one after the last watched.
func fnNextUp(srv store.MountServer, gw, showID string) (*MSItem, error) {
	if info, err := fnPlayInfoOf(srv, showID, ""); err == nil && info.Type == "Episode" && info.GUID != "" {
		it := info.Item
		it.GUID, it.Type, it.ParentGUID = info.GUID, "Episode", firstNonEmptyStr(info.ParentGUID, it.ParentGUID)
		if it.Position = info.Position; !it.played() {
			ms := fnToMS(srv, gw, it, fnShowOf(srv, it))
			return &ms, nil
		}
	}
	list, err := fnAllEpisodes(srv, showID)
	if err != nil {
		return nil, err
	}
	pick := slices.IndexFunc(list, func(it fnItem) bool { return it.position() > 0 && !it.played() })
	if pick < 0 {
		for i, it := range list {
			if it.played() {
				pick = i
			}
		}
		pick++
	}
	if pick >= len(list) {
		return nil, nil
	}
	ms := fnToMS(srv, gw, list[pick], fnShowOf(srv, list[pick]))
	return &ms, nil
}

/* ---------- One item ---------- */

func fnItemPage(srv store.MountServer, gw, id string) (MSItem, error) {
	if l, ok, err := fnFindLibrary(srv, id); ok || err != nil {
		return fnView(srv, gw, l), err
	}
	it, err := fnItemOf(srv, id)
	if err != nil {
		return MSItem{}, err
	}
	if it.playable() {
		// Where it was left: the playing answer has it for certain.
		if info, err := fnPlayInfoOf(srv, id, ""); err == nil && info.GUID == id {
			it.Position, it.WatchedAt = info.Position, 0
			if it.Duration == 0 {
				it.Duration = info.Item.Duration
			}
		}
	}
	return fnToMS(srv, gw, it, fnShowOf(srv, it)), nil
}

func fnSetPlayed(srv store.MountServer, id string, played bool) error {
	return fnMark(srv, "/item/watched", http.MethodPost, id, played)
}

func fnSetFavorite(srv store.MountServer, id string, fav bool) error {
	return fnMark(srv, "/item/favorite", http.MethodPut, id, fav)
}

// fnMark sets one of the user's marks (with method) or takes it back.
func fnMark(srv store.MountServer, path, method, id string, on bool) error {
	if !on {
		method = http.MethodDelete
	}
	return fnDo(context.Background(), srv, fnRequest{method: method, path: path, body: map[string]any{"item_guid": id}}, nil)
}

// fnFrames reads a rate such as "24000/1001".
func fnFrames(s string) float64 {
	a, b, ok := strings.Cut(s, "/")
	n, _ := strconv.ParseFloat(a, 64)
	if d, _ := strconv.ParseFloat(b, 64); ok {
		if d == 0 {
			return 0
		}
		n /= d
	}
	return math.Round(n*1000) / 1000
}

// fnSources are an item's versions, the one the server plays first.
func fnSources(srv store.MountServer, itemID, first string, st fnStreams) []MSSource {
	out := []MSSource{}
	for _, f := range st.Files {
		name := fnVersionName(f.name())
		src := MSSource{ID: f.GUID, Name: f.name(), Path: f.Path, Size: int64(f.Size), Streams: []MSStream{}, StreamURL: fnStreamAddr(srv, itemID, f.GUID)}
		if i := strings.LastIndexByte(name, '.'); i >= 0 {
			src.Container = strings.ToLower(name[i+1:])
		}
		for _, v := range st.Videos {
			if v.Media != f.GUID {
				continue
			}
			ms := MSStream{Type: "Video", Index: int(v.Index), Codec: v.Codec, Profile: v.Profile, Title: v.Title, Width: int(v.Width), Height: int(v.Height),
				BitDepth: int(v.BitDepth), BitRate: int64(v.BPS), FrameRate: fnFrames(firstNonEmptyStr(v.Rate, v.RealRate)), AspectRatio: v.Aspect,
				ColorPrimaries: v.Primaries, ColorTransfer: v.Transfer, ColorSpace: v.Space, DvProfile: int(v.DvProfile), VideoRange: "HDR"}
			switch hdr, _ := fnRange(v.Range); hdr {
			case "DV":
				ms.VideoRangeType = "DOVI"
			case "HDR10+":
				ms.VideoRangeType = "HDR10Plus"
			case "SDR":
				ms.VideoRange, ms.VideoRangeType = "SDR", "SDR"
			default:
				ms.VideoRangeType = hdr
			}
			if src.Bitrate == 0 && v.Duration > 0 {
				src.Bitrate = int64(f.Size) * 8 / int64(v.Duration)
			}
			src.Streams = append(src.Streams, ms)
		}
		for _, a := range st.Audios {
			if a.Media == f.GUID {
				src.Streams = append(src.Streams, MSStream{Type: "Audio", Index: int(a.Index), Codec: a.Codec, Profile: a.Profile, Title: a.Title, Language: a.Language,
					Channels: int(a.Channels), ChannelLayout: a.Layout, SampleRate: int(a.Rate), BitRate: int64(a.BPS), IsDefault: a.Default > 0})
			}
		}
		for _, s := range st.Subtitles {
			if s.Media == f.GUID {
				src.Streams = append(src.Streams, MSStream{Type: "Subtitle", Index: int(s.Index), Codec: firstNonEmptyStr(s.Codec, s.Format), Title: s.Title, Language: s.Language,
					IsDefault: s.Default > 0, IsForced: s.Forced > 0, IsExternal: s.External > 0})
			}
		}
		out = append(out, src)
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].ID == first && out[j].ID != first })
	if len(out) > 0 {
		out[0].StreamURL = fnStreamAddr(srv, itemID, "") // as the lists have it
	}
	return out
}

func fnPeopleOf(srv store.MountServer, id string) []fnPerson {
	var out struct {
		List []fnPerson `json:"list"`
	}
	_ = fnPost(srv, "/person/list/"+url.PathEscape(id), map[string]any{}, &out)
	return out.List
}

// fnCast is an item's cast and crew. The server keeps a show's with its
// seasons.
func fnCast(srv store.MountServer, gw string, it fnItem) []ItemPerson {
	list := fnPeopleOf(srv, it.GUID)
	if len(list) == 0 {
		switch it.Type {
		case "Episode":
			list = fnPeopleOf(srv, it.ParentGUID)
		case "TV":
			seasons, _ := fnSeasonList(srv, it.GUID)
			for _, s := range seasons[:min(len(seasons), 3)] {
				list = append(list, fnPeopleOf(srv, s.GUID)...)
			}
		}
	}
	rank := map[string]int{"Actor": 0, "Director": 1, "Writer": 2, "Producer": 3}
	job := func(p fnPerson) string {
		if p.Job == "Screenplay" {
			return "Writer"
		}
		return p.Job
	}
	sort.SliceStable(list, func(i, j int) bool {
		a, b := rank[job(list[i])], rank[job(list[j])]
		return a < b || a == b && list[i].Order < list[j].Order
	})
	var out []ItemPerson
	seen := map[string]bool{}
	actors := 0
	for _, p := range list {
		typ := job(p)
		if _, known := rank[typ]; !known || p.Name == "" || seen[typ+p.Name] {
			continue
		}
		if typ == "Actor" {
			if actors++; actors > 30 {
				continue
			}
		}
		seen[typ+p.Name] = true
		out = append(out, ItemPerson{ID: p.GUID, Name: p.Name, Role: p.Role, Type: typ, ImageURL: fnImage(gw, srv, p.Picture, 240)})
		if len(out) == 40 {
			break
		}
	}
	return out
}

func fnDetail(srv store.MountServer, gw, id string) (ItemDetail, error) {
	it, err := fnItemOf(srv, id)
	if err != nil {
		return emptyDetail(), err
	}
	var (
		wg      sync.WaitGroup
		of      fnShow
		people  []ItemPerson
		streams fnStreams
		info    fnPlayInfo
		names   map[int]string
	)
	wg.Go(func() { of = fnShowOf(srv, it) })
	wg.Go(func() { people = fnCast(srv, gw, it) })
	wg.Go(func() { names = fnGenreMap(srv, i18n.Lang()) })
	if it.playable() {
		wg.Go(func() { info, _ = fnPlayInfoOf(srv, id, "") })
		wg.Go(func() {
			// A film the server hasn't read yet takes it long: the page
			// doesn't wait for that.
			ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
			defer cancel()
			streams, _ = fnStreamsOf(ctx, srv, id)
		})
	}
	wg.Wait()
	if info.GUID == id {
		it.Position, it.WatchedAt = info.Position, 0
	}
	ms := fnToMS(srv, gw, it, of)
	d := ItemDetail{
		ID: id, Type: ms.Type, Name: ms.Name, OriginalTitle: ms.OriginalTitle, Overview: ms.Overview, Year: ms.Year, PremiereDate: ms.PremiereDate,
		Status: ms.Status, RuntimeSec: ms.RuntimeSec, Rating: ms.Rating, OfficialRate: ms.OfficialRating, PosterURL: ms.PosterURL, BackdropURL: ms.BackdropURL,
		LogoURL: ms.LogoURL, SeriesName: ms.SeriesName, EpisodeLabel: ms.EpisodeLabel, Played: ms.Played, PositionSec: ms.PositionSec, People: people,
		Sources: fnSources(srv, id, info.MediaGUID, streams),
	}
	if it.Type == "TV" {
		d.SeasonCount, d.EpisodeCount = ms.ChildCount, ms.EpisodeCount
		if ms.Status == "Ended" && len(it.LastAirDate) >= 10 {
			d.EndDate = it.LastAirDate[:10]
		}
	}
	if d.BackdropURL == "" && it.Type == "Episode" {
		d.BackdropURL = fnImage(gw, srv, it.still(), 1920)
	}
	for _, g := range it.Genres {
		if n, err := strconv.Atoi(g); err == nil {
			g = names[n]
		}
		if g != "" {
			d.Genres = append(d.Genres, g)
			d.GenreLinks = append(d.GenreLinks, MSLink{Name: g})
		}
	}
	d.ExternalLinks = externalLinks(nil, fnIDs(it), d.Type)
	d.markAdult()
	return fillDetail(d), nil
}

func fnPersonPage(srv store.MountServer, gw, id string) (MSPerson, error) {
	p := MSPerson{ID: id, Links: []MSLink{}}
	var r struct {
		Name      string `json:"name"`
		Biography string `json:"biography"`
		Profile   fnText `json:"profile"`
		IMDB      pxStr  `json:"imdb_id"`
	}
	if err := fnGet(srv, "/person/"+url.PathEscape(id), nil, &r); err != nil {
		return p, err
	}
	p.Name, p.Overview, p.ImageURL = r.Name, strings.TrimSpace(r.Biography), fnImage(gw, srv, r.Profile, 480)
	if strings.HasPrefix(string(r.IMDB), "nm") {
		p.Links = append(p.Links, MSLink{Name: "IMDb", URL: "https://www.imdb.com/name/" + url.PathEscape(string(r.IMDB))})
	}
	return p, nil
}

/* ---------- IDs elsewhere ---------- */

// fnIDs is what an item is called elsewhere: IMDb's ID is the only one the
// server tells (trim_id is its own).
func fnIDs(it fnItem) map[string]string {
	if id := strings.TrimSpace(string(it.IMDB)); strings.HasPrefix(id, "tt") {
		return map[string]string{"imdb": id}
	}
	return map[string]string{}
}

func fnOutside(srv store.MountServer, id string) (OutsideItem, error) {
	it, err := fnItemKept(srv, id)
	if err != nil {
		return OutsideItem{}, err
	}
	out := OutsideItem{Type: fnTypes[it.Type], IDs: fnIDs(it)}
	switch it.Type {
	case "TV":
		out.ShowID, out.Show = id, out.IDs
	case "Season", "Episode":
		of := fnShowOf(srv, it)
		out.ShowID, out.Show, out.Season = of.show.GUID, fnIDs(of.show), int(it.Season)
		if it.Type == "Episode" {
			out.Episode = int(it.Episode)
		}
	}
	return out, nil
}

/* ---------- Folders (browsing and the home page's libraries) ---------- */

// listFeiniu browses "/" (libraries) and "/<library>/<id>…" (folders, shows,
// seasons).
func listFeiniu(srv store.MountServer, gw, p string) ([]Entry, []Crumb, error) {
	libs, err := fnLibraryList(srv)
	if err != nil {
		return nil, nil, err
	}
	var out []Entry
	crumbs := []Crumb{{Name: srv.Name, Path: "/"}}
	views := map[string]MSItem{}
	for _, l := range libs {
		v := fnView(srv, gw, l)
		views[v.ID] = v
		out = append(out, Entry{Name: v.Name, Path: "/" + v.ID, Kind: "library", PosterURL: v.PosterURL})
	}
	segs := strings.FieldsFunc(p, func(r rune) bool { return r == '/' })
	if len(segs) == 0 {
		return out, crumbs, nil
	}
	acc := ""
	for _, id := range segs {
		acc += "/" + id
		crumbs = append(crumbs, Crumb{Name: fnName(srv, id), Path: acc})
	}
	parent := segs[len(segs)-1]
	q := fnQuery{types: fnShelfTypes, sort: "sort_title", asc: true}
	var list []fnItem
	if _, ok := views[parent]; ok {
		q.library = parent
		list, err = q.all(srv)
	} else {
		list, err = fnChildren(srv, parent, q)
	}
	if err != nil {
		return nil, nil, err
	}
	out = nil
	kinds := map[string]string{"Series": "series", "Season": "season"}
	for _, it := range fnToMSAll(srv, gw, list, false) {
		e := Entry{Name: it.Name, Path: acc + "/" + it.ID, Kind: firstNonEmptyStr(kinds[it.Type], "folder"), Year: it.Year, ChildCount: it.ChildCount, PosterURL: it.PosterURL}
		if it.Media != nil {
			e.Kind, e.Media = "video", it.Media
		}
		out = append(out, e)
	}
	return out, crumbs, nil
}

func fnName(srv store.MountServer, id string) string {
	if v, ok := fnNames.Load(fnKey2(srv, id)); ok && v.(string) != "" {
		return v.(string)
	}
	if it, err := fnItemKept(srv, id); err == nil && it.name() != "" {
		return it.name()
	}
	return "…"
}

// scanFeiniu lists the newest films and episodes of each library (or show)
// the user added to the home page.
func scanFeiniu(srv store.MountServer, gw string, roots []string) ([]MediaItem, []ScanGap, error) {
	items := []MediaItem{}
	var gaps []ScanGap
	var first error
	for _, root := range roots {
		id := root[strings.LastIndexByte(strings.TrimRight(root, "/"), '/')+1:]
		if id = strings.Trim(id, "/"); id == "" {
			continue
		}
		list, err := fnNewest(srv, id)
		if err != nil {
			if first == nil {
				first = err
			}
			if !IsNotFound(err) {
				gaps = append(gaps, ScanGap{Root: root})
			}
			continue
		}
		name := fnName(srv, id)
		for _, it := range fnToMSAll(srv, gw, list, false) {
			if it.Media != nil {
				it.Media.Library, it.Media.LibraryPath = name, root
				items = append(items, *it.Media)
			}
		}
	}
	if len(items) == 0 && first != nil {
		return items, gaps, first
	}
	return items, gaps, nil
}

// fnNewest is what plays of a library or a folder, the newest first.
func fnNewest(srv store.MountServer, id string) ([]fnItem, error) {
	_, library, err := fnFindLibrary(srv, id)
	if err != nil {
		return nil, err
	}
	if !library {
		it, err := fnItemKept(srv, id)
		if err == nil && it.Type == "TV" {
			return fnAllEpisodes(srv, id)
		}
		return fnChildren(srv, id, fnQuery{})
	}
	l, err := fnQuery{library: id, types: []string{"Movie", "Video", "Episode"}}.page(srv, 1, 120)
	if err != nil || slices.ContainsFunc(l.List, func(it fnItem) bool { return it.Type == "Episode" }) {
		return l.List, err
	}
	// No episodes: there are no shows, or the list has them only as shows.
	shows, err := fnQuery{library: id, types: []string{"TV"}}.page(srv, 1, 20)
	if err != nil {
		return l.List, nil
	}
	lists := make([][]fnItem, len(shows.List))
	eachAtOnce(len(lists), func(i int) { lists[i], _ = fnAllEpisodes(srv, shows.List[i].GUID) })
	return append(l.List, slices.Concat(lists...)...), nil
}
