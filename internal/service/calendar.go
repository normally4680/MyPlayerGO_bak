package service

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"maps"
	"math"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/egoist/mygo"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// 日历: which anime airs on which day of the week. The week comes from
// Bangumi with one request, the times from the table of package bangumi, the
// pictures and texts from TMDB. A show's page and from where it can be played
// are in calendarshow.go.
//
//	<DataDir>/calendar/week.json        the week as Bangumi has it
//	<DataDir>/calendar/covers/          its covers
//	<DataDir>/calendar/shows/<id>.json  what Bangumi says of a show once opened
//	accounts/<id>/calendar/servers.json the media servers' series
//	accounts/<id>/calendar/marks.json   what was watched on them
//	accounts/<id>/bangumi/collection.json  written by bgmRead (bangumi.go)

// CalendarItem is one show of the week's broadcasts (frontend: types/app.ts).
type CalendarItem struct {
	ID       int     `json:"id"`
	Title    string  `json:"title"`
	Original string  `json:"original,omitempty"`
	Weekday  int     `json:"weekday"` // 1 (Monday) to 7, here
	At       int64   `json:"at"`      // unix ms; 0: only the day is known
	Ep       int     `json:"ep"`
	Eps      int     `json:"eps"`
	Score    float64 `json:"score"`
	Doing    int     `json:"doing"`
	CoverURL string  `json:"coverUrl,omitempty"`
	TmdbID   int     `json:"tmdbId,omitempty"`
	Watching bool    `json:"watching"`
	Seen     int     `json:"seen"`
	Have     bool    `json:"have"`
	Region   string  `json:"region"` // jp, cn, west or other
}

type CalendarState struct {
	Items    []CalendarItem `json:"items"`
	At       int64          `json:"at"`
	Loading  bool           `json:"loading"`
	Error    string         `json:"error,omitempty"`
	SignedIn bool           `json:"signedIn"`
}

// CalendarArt is a show's big picture.
type CalendarArt struct {
	ID          int      `json:"id"`
	BackdropURL string   `json:"backdropUrl,omitempty"`
	LogoURL     string   `json:"logoUrl,omitempty"`
	Overview    string   `json:"overview,omitempty"`
	Genres      []string `json:"genres"`
}

// CalendarEvent tells the pages the week when something of it changed.
var CalendarEvent = mygo.NewEvent[CalendarState]("myplayergo:calendar")

const (
	calWeekFor    = 6 * time.Hour
	calAgain      = time.Minute // after a failure
	calGoneFor    = 10 * time.Minute
	calCoverFor   = 60 * 24 * time.Hour
	calSettle     = 700 * time.Millisecond
	calCoverAgain = 800 * time.Millisecond
	calLater      = 150 * time.Millisecond // an answer has arrived by then
	calArtMost    = 8
	calArtWait    = 5 * time.Second
	calTextFor    = 7 * 24 * time.Hour

	calEpsFor   = 3 * 24 * time.Hour // how many episodes the shows have
	calEpsWait  = 10 * time.Second
	calDatesFor = 5 * 24 * time.Hour  // the days of a show's episodes
	calDatesAll = 14 * 24 * time.Hour // the same once all of them are known
	calDates    = 120                 // shows asked for them at a time
	calLongAgo  = 400 * 24 * time.Hour
)

type calWeek struct {
	At    int64          `json:"at"` // unix ms
	Shows []bangumi.Show `json:"shows"`
	EpsAt int64          `json:"epsAt,omitempty"` // when the numbers of episodes were read
}

// calText is what Bangumi says of a show, kept.
type calText struct {
	SubjectAt int64                 `json:"subjectAt,omitempty"` // unix ms
	Subject   scrape.Subject        `json:"subject"`
	EpsAt     int64                 `json:"epsAt,omitempty"`
	Eps       []bangumi.EpisodeText `json:"eps,omitempty"`
}

type calendar struct {
	a   *AppAPI
	dir string
	now func() time.Time
	loc func() *time.Location
	hc  *http.Client

	mu      sync.Mutex
	opened  bool // in this run
	week    *calWeek
	reading bool
	dating  bool // reading the days of episodes
	tried   time.Time
	fail    string
	last    []byte      // the state the pages have
	timer   *time.Timer // one to be told
	texts   map[int]calText
	arts    map[int]*calFlight
	covers  map[string]*calFlight
	gone    map[string]bool // files that aren't there any more, by their match's key
	goneAt  time.Time
	acc     *calAccount
	shows   map[int]*calShow             // being opened
	served  map[int]map[string]calServed // the servers' last answers, by show and server
	mine    map[int]calMine              // seen at Bangumi, by show
	locks   map[int]*sync.Mutex          // asking Bangumi for a show

	telling sync.Mutex  // one at a time: the last told is the newest
	quiet   atomic.Bool // nothing is told any more (tests)
	work    sync.WaitGroup

	files sync.Mutex // writing any of the files
	slots chan struct{}
}

// calFlight is something under way that several wait for.
type calFlight struct {
	done chan struct{}
	art  CalendarArt
	ok   bool // a cover was fetched, a server's list read
}

func (a *AppAPI) calendar() *calendar {
	a.calOnce.Do(func() {
		c := &calendar{
			a: a, dir: filepath.Join(a.store.DataDir, "calendar"), now: time.Now, loc: func() *time.Location { return time.Local },
			hc: onlineClient(20 * time.Second), texts: map[int]calText{}, arts: map[int]*calFlight{}, covers: map[string]*calFlight{},
			gone: map[string]bool{}, slots: make(chan struct{}, 6), shows: map[int]*calShow{}, served: map[int]map[string]calServed{},
			mine: map[int]calMine{}, locks: map[int]*sync.Mutex{},
		}
		a.gateway.HandleFunc(calCoverPath, c.serveCover)
		a.cal.Store(c)
	})
	return a.cal.Load()
}

func (c *calendar) ms() int64 { return c.now().UnixMilli() }

func (c *calendar) kept() *calWeek {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.week == nil {
		c.week = &calWeek{}
		if !readJSONFile(filepath.Join(c.dir, "week.json"), c.week) {
			c.week = &calWeek{}
		}
	}
	return c.week
}

// save writes one of the kept files.
func (c *calendar) save(p string, v any) {
	c.files.Lock()
	defer c.files.Unlock()
	if err := writeJSONFile(p, v); err != nil {
		log.Printf("calendar: %v", err)
	}
}

/* ---------- The week ---------- */

// CalendarState is the week as it is known, at once. What is older than six
// hours is read again in the background (myplayergo:calendar follows).
func (a *AppAPI) CalendarState() CalendarState {
	c := a.calendar()
	c.open(false)
	return c.told()
}

// CalendarRefresh reads the week again now, in the background too.
func (a *AppAPI) CalendarRefresh() CalendarState {
	c := a.calendar()
	c.open(true)
	return c.told()
}

// open starts what the calendar needs and doesn't have.
func (c *calendar) open(force bool) {
	w := c.kept()
	c.mu.Lock()
	c.opened = true
	old := c.now().Sub(time.UnixMilli(w.At))
	if !c.reading && (force || (old > calWeekFor || old < 0) && c.now().Sub(c.tried) > calAgain) {
		c.reading, c.tried = true, c.now()
		c.work.Go(c.read)
	}
	gone := c.now().Sub(c.goneAt) > calGoneFor
	if gone {
		c.goneAt = c.now()
	}
	c.mu.Unlock()
	if gone {
		c.work.Go(c.lookForFiles)
	}
	c.askServers(force)
	c.askCollection()
}

func (c *calendar) read() {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	var shows []bangumi.Show
	err := c.ask(func(cl *bangumi.Client) (err error) {
		shows, err = cl.Calendar(ctx)
		return err
	})
	epsAt := int64(0)
	if err == nil {
		epsAt = c.countEps(ctx, shows)
	}
	c.mu.Lock()
	c.reading, c.fail = false, ""
	if err != nil {
		c.fail = i18n.T("svc.err.bangumiReach")
	} else {
		c.week = &calWeek{At: c.ms(), Shows: shows, EpsAt: epsAt}
	}
	w := c.week
	c.mu.Unlock()
	if err != nil {
		log.Printf("calendar: %v", err)
	} else {
		c.save(filepath.Join(c.dir, "week.json"), w)
		c.dropCovers()
	}
	c.tell()
	// Megabytes once a week: the page doesn't wait for them.
	long, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	tb := c.a.bgm().tables
	was := tb.Get()
	if err := tb.Update(long); err != nil {
		log.Printf("calendar: table: %v", err)
	}
	if tb.Get() != was {
		c.checkServers()
		c.tell()
	}
	c.readDates(long)
}

// countEps fills in how many episodes the shows have and where they are from,
// by the lists of the months they began in: without the first nobody can tell
// which are over. It says when they were read.
func (c *calendar) countEps(ctx context.Context, shows []bangumi.Show) int64 {
	old := c.kept()
	had := map[int]bangumi.Show{}
	months, fresh := map[string]int{}, false // a week kept by v0.2.3 has no regions
	for _, s := range old.Shows {
		had[s.ID] = s
		fresh = fresh || s.Region != ""
	}
	for i, s := range shows {
		was, known := had[s.ID]
		if shows[i].Eps == 0 {
			shows[i].Eps = was.Eps
		}
		shows[i].Region = was.Region
		d, err := time.Parse(time.DateOnly, s.Date)
		if err != nil || c.now().Sub(d) > calLongAgo {
			continue
		}
		fresh = fresh && known
		months[s.Date[:7]]++
	}
	if fresh && c.ms()-old.EpsAt < calEpsFor.Milliseconds() {
		return old.EpsAt
	}
	ctx, cancel := context.WithTimeout(ctx, calEpsWait)
	defer cancel()
	more, all := map[int]bangumi.SeasonShow{}, true
	for m, n := range months {
		d, err := time.Parse("2006-01", m)
		if err != nil || n < 3 { // a season is one month's; others can do without
			continue
		}
		err = c.ask(func(cl *bangumi.Client) error {
			l, err := cl.Season(ctx, d.Format(time.DateOnly), d.AddDate(0, 1, 0).Format(time.DateOnly))
			maps.Copy(more, l)
			return err
		})
		if err != nil {
			log.Printf("calendar: numbers of episodes: %v", err)
			all = false
		}
	}
	for i, s := range shows {
		x := more[s.ID]
		if x.Eps > 0 {
			shows[i].Eps = x.Eps
		}
		if x.Region != "" {
			shows[i].Region = x.Region
		}
	}
	if !all {
		return 0
	}
	return c.ms()
}

// readDates asks for the days of the episodes: only they tell of a week that
// is left out (around New Year most are). First where the calendar can tell
// nothing without them, Bangumi not saying how many episodes there are or no
// time being known; then for shows on this week, then for those that should be
// over by the count.
func (c *calendar) readDates(ctx context.Context) {
	c.mu.Lock()
	busy := c.dating
	c.dating = true
	c.mu.Unlock()
	if busy {
		return
	}
	defer func() {
		c.mu.Lock()
		c.dating = false
		c.mu.Unlock()
	}()
	now := c.now().In(c.loc())
	from, to := weekOf(now)
	tb := c.a.bgm().tables.Get()
	var first, then, last []int
	for _, s := range c.kept().Shows {
		d, err := time.ParseInLocation(time.DateOnly, s.Date, now.Location())
		t := c.text(s.ID)
		keep := calDatesFor
		if datedTo(t.Eps, to) {
			keep = calDatesAll
		}
		if err != nil || now.Sub(d) > calLongAgo || t.EpsAt > 0 && (c.ms()-t.EpsAt < keep.Milliseconds() || endedBefore(t.Eps, from)) {
			continue
		}
		air, known := tb.Air(s.ID)
		_, n, ok := air.From(from)
		switch counted := known && ok && air.Counted(); {
		case known && !air.End.IsZero():
		case s.Eps == 0 || !counted:
			first = append(first, s.ID)
		case n <= s.Eps:
			then = append(then, s.ID)
		case n <= s.Eps+3:
			last = append(last, s.ID)
		}
	}
	ids := slices.Concat(first, then, last)
	next := make(chan int)
	var wg sync.WaitGroup
	for range 3 {
		wg.Go(func() {
			for id := range next {
				c.readList(ctx, id)
				time.Sleep(bangumi.Pace)
			}
		})
	}
	for _, id := range ids[:min(len(ids), calDates)] {
		if ctx.Err() != nil || c.quiet.Load() {
			break
		}
		next <- id
	}
	close(next)
	wg.Wait()
	if len(ids) > 0 {
		c.tell()
	}
}

// ask puts a question that needs no sign-in to Bangumi: at the address the
// user named for it, then at its own.
func (c *calendar) ask(f func(cl *bangumi.Client) error) error {
	own := c.a.bgm().cl
	if m := c.a.store.Snapshot().Settings.BangumiAPIURL; m != "" {
		if err := f(&bangumi.Client{HTTP: own.HTTP, API: strings.TrimRight(m, "/")}); err == nil {
			return nil
		}
	}
	return f(own)
}

// told is the state, noted as what the pages have.
func (c *calendar) told() CalendarState {
	s := c.state()
	b, _ := json.Marshal(s)
	c.mu.Lock()
	c.last = b
	c.mu.Unlock()
	// What came while this was put together.
	time.AfterFunc(calLater, c.tell)
	return s
}

// tell sends the state if it isn't what the pages have.
func (c *calendar) tell() {
	c.telling.Lock()
	defer c.telling.Unlock()
	if c.quiet.Load() {
		return
	}
	s := c.state()
	b, _ := json.Marshal(s)
	c.mu.Lock()
	same := bytes.Equal(b, c.last)
	c.last = b
	c.mu.Unlock()
	if !same {
		CalendarEvent.Broadcast(s)
	}
}

// calendarChanged is called when something the calendar shows may have
// changed; many calls make one look. Before it was opened nothing happens.
func (a *AppAPI) calendarChanged() {
	c := a.cal.Load()
	if c == nil {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.opened || c.timer != nil {
		return
	}
	c.timer = time.AfterFunc(calSettle, func() {
		c.mu.Lock()
		c.timer = nil
		c.mu.Unlock()
		c.tell()
	})
}

/* ---------- Days, times and episodes ---------- */

// japan has no daylight saving time.
var japan = time.FixedZone("JST", 9*60*60)

// calPlace is where a show stands in a week.
type calPlace struct {
	day int
	at  time.Time // zero: only the day is known
	ep  int
}

// weekOf is the Monday the week of now begins with, and the next one.
func weekOf(now time.Time) (from, to time.Time) {
	d := (int(now.Weekday()) + 6) % 7
	y, m, day := now.Date()
	return time.Date(y, m, day-d, 0, 0, 0, 0, now.Location()), time.Date(y, m, day-d+7, 0, 0, 0, 0, now.Location())
}

// placeOf tells the day, time and episode of a show in the week of now, in
// now's time zone; false when nothing of it airs then. known: air says
// something. list are its episodes, if they were read, eps how many there
// will be, 0 if nobody knows.
func placeOf(s bangumi.Show, air bangumi.Air, known bool, list []bangumi.EpisodeText, eps int, now time.Time) (calPlace, bool) {
	from, to := weekOf(now)
	p := calPlace{day: s.Weekday}
	if known && (!air.End.IsZero() && air.End.Before(from) || !air.Begin.Before(to)) {
		return p, false
	}
	if !known || air.Every == bangumi.NoRule {
		return p.byDay(s, list, eps, from, to)
	}
	since := from
	if air.Every == 1 { // every day: today's
		since = time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, now.Location())
	}
	at, n, ok := air.From(since)
	if !ok || !at.Before(to) && (n == 1 || air.Every == bangumi.Monthly) {
		return p, false
	}
	if !air.End.IsZero() && at.After(air.End) {
		at = air.End // the last one came at another time
	}
	p.at = at
	p.day = (int(at.In(now.Location()).Weekday())+6)%7 + 1
	ep, sure := epOn(list, at)
	switch {
	case sure:
		p.ep = ep
		return p, ep > 0
	case !air.End.IsZero(): // it is known when it ends
		if air.Counted() && (eps == 0 || n <= eps) {
			p.ep = n
		}
		return p, true
	case endedBefore(list, from) && len(list) > 1:
		return p, false
	case !air.Counted():
		return p, true
	}
	p.ep = n
	return p, eps == 0 || n <= eps
}

// byDay is placeOf for a show of which no time is known.
func (p calPlace) byDay(s bangumi.Show, list []bangumi.EpisodeText, eps int, from, to time.Time) (calPlace, bool) {
	began, err := time.ParseInLocation(time.DateOnly, s.Date, from.Location())
	if err == nil && !began.Before(to) {
		return p, false
	}
	n, later := 0, false
	for i, e := range list {
		d, err := time.ParseInLocation(time.DateOnly, e.Air, from.Location())
		switch {
		case err != nil:
		case !d.Before(to):
			later = true
		case !d.Before(from):
			p.ep, p.day = epNumber(e, i), (int(d.Weekday())+6)%7+1
			n++
		}
	}
	switch {
	case n == 1:
		return p, true
	case n > 1: // several at once, or one a day
		p.ep, p.day = 0, s.Weekday
		return p, true
	case later || endedBefore(list, from):
		return p, false
	}
	// One a week, as far as anybody knows.
	if eps == 0 {
		eps = len(list)
	}
	return p, eps == 0 || err != nil || int(from.Sub(began).Hours()/24+6)/7 < eps
}

// datedTo: the days of the episodes are known beyond t.
func datedTo(list []bangumi.EpisodeText, t time.Time) bool {
	return slices.ContainsFunc(list, func(e bangumi.EpisodeText) bool {
		d, err := time.ParseInLocation(time.DateOnly, e.Air, t.Location())
		return err == nil && !d.Before(t)
	})
}

// endedBefore: the days of all episodes are known, and the last was before t.
func endedBefore(list []bangumi.EpisodeText, t time.Time) bool {
	for _, e := range list {
		if d, err := time.ParseInLocation(time.DateOnly, e.Air, t.Location()); err != nil || !d.Before(t) {
			return false
		}
	}
	return len(list) > 0
}

// epNumber is an episode's number in its subject; i is its place.
func epNumber(e bangumi.EpisodeText, i int) int {
	if n := int(e.Ep); n > 0 && float64(n) == e.Ep {
		return n
	}
	return i + 1
}

// epOn is the episode a list has for a broadcast. Sure with 0: the list
// says that none is on. A programme after midnight counts for the evening
// before at some stations.
func epOn(list []bangumi.EpisodeText, at time.Time) (ep int, sure bool) {
	t := at.In(japan)
	day, eve := t.Format(time.DateOnly), ""
	if t.Hour() < 6 {
		eve = t.AddDate(0, 0, -1).Format(time.DateOnly)
	}
	later, off := false, 4
	for i, e := range list {
		if e.Air == day {
			return epNumber(e, i), true
		}
		d, err := time.ParseInLocation(time.DateOnly, e.Air, japan)
		if err != nil {
			continue
		}
		later = later || e.Air > day
		far := int(math.Abs(math.Round(d.Sub(t.Truncate(24*time.Hour)).Hours() / 24)))
		if e.Air == eve {
			far = 0
		}
		if far < off {
			ep, off = epNumber(e, i), far
		}
	}
	return ep, ep > 0 || later
}

// title of a show in the language of the film data.
func (c *calendar) title(name, cn string) string {
	if cn != "" && strings.HasPrefix(metaLanguage(c.a.store.Snapshot().Settings), "zh") || name == "" {
		return cn
	}
	return name
}

// state puts the week together from what is on this PC.
func (c *calendar) state() CalendarState {
	w := c.kept()
	st := c.a.store.Snapshot()
	b := c.a.bgm()
	dir := c.a.bgmDir()
	_, signed := readBgm(dir)
	c.mu.Lock()
	out := CalendarState{Items: []CalendarItem{}, At: w.At, Loading: c.reading, Error: c.fail, SignedIn: signed}
	gone := maps.Clone(c.gone)
	c.mu.Unlock()
	k := calKnown{tb: b.tables.Get(), files: c.filesOf(st, idsOf(w.Shows), gone), marks: newCalMarks(st), have: c.onServers(st, w.Shows)}
	if signed {
		k.col, k.seen = b.collection(dir), b.seen(dir)
	}
	for _, s := range w.Shows {
		if it, ok := c.item(s, k); ok {
			out.Items = append(out.Items, it)
		}
	}
	slices.SortStableFunc(out.Items, func(x, y CalendarItem) int {
		at := func(i CalendarItem) int64 {
			if i.At == 0 {
				return 1 << 62
			}
			return i.At
		}
		switch {
		case x.Weekday != y.Weekday:
			return x.Weekday - y.Weekday
		case at(x) < at(y):
			return -1
		case at(x) > at(y):
			return 1
		}
		return y.Doing - x.Doing
	})
	return out
}

func idsOf(shows []bangumi.Show) map[int]bool {
	ids := make(map[int]bool, len(shows))
	for _, s := range shows {
		ids[s.ID] = true
	}
	return ids
}

// calKnown is what an item is made of beside the week's list.
type calKnown struct {
	tb    *bangumi.Table
	files map[int][]calFile
	marks calMarks
	have  map[int]bool
	col   map[int]bgmCollected
	seen  bgmSeen
}

// item is false for a show with nothing on this week; it is filled in all the
// same.
func (c *calendar) item(s bangumi.Show, k calKnown) (CalendarItem, bool) {
	air, known := k.tb.Air(s.ID)
	text := c.text(s.ID)
	col := k.col[s.ID]
	eps := 0
	for _, n := range []int{text.Subject.Eps, col.Eps, s.Eps, air.Total()} {
		if eps == 0 {
			eps = n
		}
	}
	p, ok := placeOf(s, air, known, text.Eps, eps, c.now().In(c.loc()))
	if n := len(text.Eps); eps == 0 && n > 1 && n >= p.ep { // as many as are listed
		eps = n
	}
	it := CalendarItem{ID: s.ID, Title: c.title(s.Name, s.NameCN), Weekday: p.day, Ep: p.ep, Eps: eps, Score: s.Score, Doing: s.Doing,
		CoverURL: c.coverURL(s.ID, s.Cover), Watching: col.Kind == bangumi.Doing, Have: k.have[s.ID] || len(k.files[s.ID]) > 0}
	if s.Name != it.Title {
		it.Original = s.Name
	}
	it.Region = string(regionOfShow(s, known))
	if !p.at.IsZero() {
		it.At = p.at.UnixMilli()
	}
	if r, ok := k.tb.Of(s.ID); ok && !r.Film {
		it.TmdbID = r.ID
	}
	seen := map[int]bool{}
	for _, f := range k.files[s.ID] {
		if k.marks.seenFile(f.path) {
			seen[f.ref.find(text.Eps)] = true
		}
	}
	c.seenOnServers(s.ID, k.marks, seen)
	for _, e := range k.seen.Subjects[s.ID].Seen {
		n := int(e.Ep)
		if n > 0 && !k.seen.Not[bgmRef{Subject: s.ID, Ep: n}.key()] {
			seen[n] = true
		}
	}
	it.Seen = max(len(seen), col.Seen)
	if col.Kind == bangumi.Done {
		it.Seen = max(it.Seen, eps)
	}
	if eps > 0 {
		it.Seen = min(it.Seen, eps)
	}
	return it, ok
}

// regionOfShow is where a show is from; without a tag that says so, what its
// name and the table (nearly all Japanese) let one think. timed: the table has
// it.
func regionOfShow(s bangumi.Show, timed bool) bangumi.Region {
	if s.Region != "" {
		return s.Region
	}
	if r := bangumi.RegionByName(s.Name); r != "" && !(r == bangumi.West && timed) {
		return r
	}
	switch {
	case timed:
		return bangumi.Japan
	case s.NameCN == "" || s.NameCN == s.Name:
		return bangumi.China
	}
	return bangumi.Other
}

/* ---------- What Bangumi says of a show ---------- */

func (c *calendar) textFile(id int) string {
	return filepath.Join(c.dir, "shows", strconv.Itoa(id)+".json")
}

// text is what is kept of a show; nothing for one never asked for.
func (c *calendar) text(id int) calText {
	c.mu.Lock()
	defer c.mu.Unlock()
	t, ok := c.texts[id]
	if !ok {
		readJSONFile(c.textFile(id), &t)
		c.texts[id] = t
	}
	return t
}

func (c *calendar) keepText(id int, f func(t *calText)) calText {
	c.text(id)
	c.mu.Lock()
	t := c.texts[id]
	f(&t)
	c.texts[id] = t
	c.mu.Unlock()
	c.save(c.textFile(id), t)
	return t
}

// one lets one at a time ask Bangumi for a show.
func (c *calendar) one(id int) (unlock func()) {
	c.mu.Lock()
	l := c.locks[id]
	if l == nil {
		l = &sync.Mutex{}
		c.locks[id] = l
	}
	c.mu.Unlock()
	l.Lock()
	return l.Unlock
}

// subject asks for a show's own page, unless it was asked lately.
func (c *calendar) subject(ctx context.Context, id int) (scrape.Subject, error) {
	defer c.one(id)()
	t := c.text(id)
	if t.SubjectAt > 0 && c.ms()-t.SubjectAt < calTextFor.Milliseconds() {
		return t.Subject, nil
	}
	s, err := c.a.meta().sc.Subject(ctx, id)
	if err != nil {
		if t.SubjectAt > 0 {
			return t.Subject, nil
		}
		return s, err
	}
	c.keepText(id, func(t *calText) { t.Subject, t.SubjectAt = s, c.ms() })
	return s, nil
}

/* ---------- The big picture ---------- */

// CalendarArt are the big pictures of at most eight shows. One that takes
// longer than the others is left out: it goes on being fetched, and is there
// when it is asked for again.
func (a *AppAPI) CalendarArt(ids []int) []CalendarArt {
	c := a.calendar()
	ids = ids[:min(len(ids), calArtMost)]
	flights := make([]*calFlight, len(ids))
	for i, id := range ids {
		flights[i] = c.art(id)
	}
	out := []CalendarArt{}
	late := time.After(calArtWait)
	over := false
	for _, f := range flights {
		if !over {
			select {
			case <-f.done:
			case <-late:
				over = true
			}
		}
		select {
		case <-f.done:
			out = append(out, f.art)
		default:
		}
	}
	return out
}

func (c *calendar) art(id int) *calFlight {
	c.mu.Lock()
	defer c.mu.Unlock()
	if f := c.arts[id]; f != nil {
		return f
	}
	f := &calFlight{done: make(chan struct{})}
	c.arts[id] = f
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
		defer cancel()
		f.art = c.makeArt(ctx, id)
		c.mu.Lock()
		delete(c.arts, id) // the pictures and texts are kept on their own
		c.mu.Unlock()
		close(f.done)
	}()
	return f
}

// details are TMDB's of a show, if that source is on and has it.
func (c *calendar) details(ctx context.Context, id int) (scrape.Meta, bool) {
	r, ok := c.a.bgm().tables.Get().Of(id)
	sc := c.a.meta().sc
	if !ok || !sc.Uses("tmdb") {
		return scrape.Meta{}, false
	}
	kind := "tv"
	if r.Film {
		kind = "movie"
	}
	m, err := sc.Fetch(ctx, "tmdb", kind, r.ID, 0, 0)
	if err != nil {
		log.Printf("calendar: %d: %v", id, err)
		return sc.Known("tmdb", kind, r.ID)
	}
	return m, true
}

func (c *calendar) makeArt(ctx context.Context, id int) CalendarArt {
	m, _ := c.details(ctx, id)
	return c.artOf(ctx, id, m)
}

// artOf fills what TMDB lacks with Bangumi's text.
func (c *calendar) artOf(ctx context.Context, id int, m scrape.Meta) CalendarArt {
	ms := c.a.meta()
	art := CalendarArt{ID: id, BackdropURL: ms.img(c.a, m.Backdrop), LogoURL: ms.img(c.a, m.Logo), Overview: m.Overview, Genres: slices.Clone(m.Genres)}
	if art.Overview == "" || len(art.Genres) == 0 {
		if s, err := c.subject(ctx, id); err == nil {
			if art.Overview == "" {
				art.Overview = s.Overview
			}
			if len(art.Genres) == 0 {
				art.Genres = slices.Clone(s.Genres)
			}
		}
	}
	if art.Genres == nil {
		art.Genres = []string{}
	}
	return art
}

/* ---------- Covers ---------- */

const calCoverPath = "/calendar/cover/"

// coverURL is a cover's address at the gateway, which fetches it when it is
// first shown. The hash makes a new cover a new address.
func (c *calendar) coverURL(id int, u string) string {
	if u == "" {
		return ""
	}
	return fmt.Sprintf("%s%s%d/%s", c.a.gateway.BaseURL, calCoverPath, id, coverName(u))
}

func coverName(u string) string {
	h := sha1.Sum([]byte(u))
	return hex.EncodeToString(h[:10]) + ".jpg"
}

var reSized = regexp.MustCompile(`^/r/\d+(/pic/)`)

// coverFrom is where a cover is fetched: 400 wide (a card is 200), over
// HTTPS, from the user's mirror if there is one.
func coverFrom(u, mirror string) string {
	p, err := url.Parse(u)
	if err != nil || p.Host != "lain.bgm.tv" {
		return ""
	}
	base := "https://lain.bgm.tv"
	if mirror != "" {
		base = strings.TrimRight(mirror, "/")
	}
	return base + "/r/400" + reSized.ReplaceAllString(p.EscapedPath(), "$1")
}

func (c *calendar) coverDir() string { return filepath.Join(c.dir, "covers") }

func (c *calendar) serveCover(w http.ResponseWriter, r *http.Request) {
	ids, name, _ := strings.Cut(strings.TrimPrefix(r.URL.Path, calCoverPath), "/")
	id, _ := strconv.Atoi(ids)
	// Only the covers of shows that are known are fetched.
	from := c.text(id).Subject.Cover
	for _, s := range c.kept().Shows {
		if s.ID == id && coverName(s.Cover) == name {
			from = s.Cover
		}
	}
	if from == "" || coverName(from) != name {
		http.NotFound(w, r)
		return
	}
	p := filepath.Join(c.coverDir(), name)
	if _, err := os.Stat(p); err != nil && !c.fetchCover(r.Context(), from, p) {
		http.Error(w, "no cover", http.StatusBadGateway)
		return
	}
	w.Header().Set("Cache-Control", "public, max-age=604800")
	http.ServeFile(w, r, p)
}

// fetchCover waits for a cover, fetched once however many ask.
func (c *calendar) fetchCover(ctx context.Context, from, to string) bool {
	c.mu.Lock()
	f := c.covers[to]
	if f == nil {
		f = &calFlight{done: make(chan struct{})}
		c.covers[to] = f
		go func() {
			c.slots <- struct{}{}
			err := c.saveCover(from, to)
			<-c.slots
			if err != nil {
				log.Printf("calendar: cover: %v", err)
			}
			f.ok = err == nil
			c.mu.Lock()
			delete(c.covers, to)
			c.mu.Unlock()
			close(f.done)
		}()
	}
	c.mu.Unlock()
	select {
	case <-f.done:
		return f.ok
	case <-ctx.Done():
		return false
	}
}

func (c *calendar) saveCover(from, to string) error {
	mirror := c.a.store.Snapshot().Settings.BangumiImageURL
	err := c.getCover(coverFrom(from, mirror), to)
	if err != nil {
		time.Sleep(calCoverAgain)
		err = c.getCover(coverFrom(from, ""), to)
	}
	return err
}

func (c *calendar) getCover(u, to string) error {
	req, err := http.NewRequest(http.MethodGet, u, nil)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", scrape.UserAgent)
	resp, err := c.hc.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK || !strings.HasPrefix(resp.Header.Get("Content-Type"), "image/") {
		return fmt.Errorf("HTTP %d, %s", resp.StatusCode, resp.Header.Get("Content-Type"))
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(to), 0o755); err != nil {
		return err
	}
	if err := os.WriteFile(to+".tmp", b, 0o644); err != nil {
		return err
	}
	return os.Rename(to+".tmp", to)
}

// dropCovers removes the covers of seasons past.
func (c *calendar) dropCovers() {
	have := map[string]bool{}
	for _, s := range c.kept().Shows {
		have[coverName(s.Cover)] = true
	}
	es, _ := os.ReadDir(c.coverDir())
	for _, e := range es {
		if fi, err := e.Info(); err == nil && !have[e.Name()] && c.now().Sub(fi.ModTime()) > calCoverFor {
			_ = os.Remove(filepath.Join(c.coverDir(), e.Name()))
		}
	}
}

/* ---------- Files on disks and shares ---------- */

// calFile is a file here that is an episode of a subject.
type calFile struct {
	key, server, path string
	ref               calRef
}

// calRef is an episode's number. Loose: it may be one counted on from the
// seasons before.
type calRef struct {
	n     int
	loose bool
}

// find is the number in the subject whose episodes are list.
func (r calRef) find(list []bangumi.EpisodeText) int {
	if !r.loose || len(list) == 0 {
		return r.n
	}
	eps := make([]bangumi.Episode, len(list))
	for i, e := range list {
		eps[i] = e.Episode
	}
	if i := bangumi.Find(eps, r.n); i >= 0 {
		return epNumber(list[i], i)
	}
	return r.n
}

// filesOf are the matched files of the subjects ids, by subject. Those of
// servers that were removed don't count, nor those in gone.
func (c *calendar) filesOf(st store.State, ids map[int]bool, gone map[string]bool) map[int][]calFile {
	b := c.a.bgm()
	tb := b.tables.Get()
	type entry struct {
		film bool
		id   int
	}
	tmdb := map[entry]bool{}
	for id := range ids {
		if r, ok := tb.Of(id); ok {
			tmdb[entry{r.Film, r.ID}] = true
		}
	}
	servers := map[string]bool{"local": true, "": true}
	for _, s := range st.Servers {
		servers[s.ID] = !isMediaServer(s)
	}
	ms := c.a.meta().store
	out := map[int][]calFile{}
	for _, k := range ms.KeysOf(func(source, kind string, id int) bool {
		if source == "bangumi" {
			return ids[id]
		}
		return (source == "tmdb" || source == "nfo") && tmdb[entry{kind != "tv", id}]
	}) {
		server, p, ok := strings.Cut(k, "|")
		if !ok || p == "" || !servers[server] || gone[k] || onlyHere(server) && !localPathHere(p) {
			continue
		}
		m, ok := ms.Get(k)
		if !ok {
			continue
		}
		if r, ok := b.ofMeta(m); ok && ids[r.Subject] {
			if server == "" {
				server = "local"
			}
			out[r.Subject] = append(out[r.Subject], calFile{key: k, server: server, path: p, ref: calRef{max(r.Ep, 1), r.Loose}})
		}
	}
	for _, l := range out {
		slices.SortFunc(l, func(x, y calFile) int { return strings.Compare(x.key, y.key) })
	}
	return out
}

func onlyHere(server string) bool { return server == "local" || server == "" }

// lookForFiles finds out which of the week's files on this PC's disks were
// deleted: their matches stay. Shares are looked at when a show is opened.
func (c *calendar) lookForFiles() {
	found := map[string]bool{} // by key: whether it is there
	for _, l := range c.filesOf(c.a.store.Snapshot(), idsOf(c.kept().Shows), nil) {
		for _, f := range l {
			if onDisk(f.path) {
				_, err := os.Stat(f.path)
				found[f.key] = !os.IsNotExist(err)
			}
		}
	}
	if c.noteFiles(found) {
		c.tell()
	}
}

// noteFiles keeps which files are there and which are gone; true if that is
// new.
func (c *calendar) noteFiles(found map[string]bool) (changed bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	for k, there := range found {
		if c.gone[k] == there {
			changed = true
			if there {
				delete(c.gone, k)
			} else {
				c.gone[k] = true
			}
		}
	}
	return changed
}

// onDisk: a path of this PC that answers at once, not a share's.
func onDisk(p string) bool { return onThisPC(p) && !strings.HasPrefix(p, `\\`) }

/* ---------- What was watched here ---------- */

// calMarks answers whether a file or a server's item was watched here, and
// how far.
type calMarks struct {
	watched map[string]bool
	files   map[string]store.HistoryEntry // by media ID
	items   map[string]store.HistoryEntry // by server|item
}

func newCalMarks(st store.State) calMarks {
	m := calMarks{watched: make(map[string]bool, len(st.Watched)), files: map[string]store.HistoryEntry{}, items: map[string]store.HistoryEntry{}}
	for _, id := range st.Watched {
		m.watched[id] = true
	}
	put := func(to map[string]store.HistoryEntry, k string, h store.HistoryEntry) {
		if was, ok := to[k]; !ok || h.PlayedAt > was.PlayedAt {
			to[k] = h
		}
	}
	for _, h := range st.History {
		if h.RemoteID != "" {
			put(m.items, h.ServerID+"|"+h.RemoteID, h)
		} else {
			put(m.files, calFileID(h.Path), h)
		}
	}
	return m
}

func calFileID(p string) string { return store.MediaID(store.StripMediaToken(p)) }

func (m calMarks) seenFile(p string) bool {
	id := calFileID(p)
	return m.watched[id] || m.files[id].Finished()
}
