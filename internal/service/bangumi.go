package service

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/egoist/mygo"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/buildinfo"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// Bangumi: episodes watched here are marked in the user's collection, and
// what they have watched there is marked as watched on files here.
//
//	accounts/<id>/bangumi/account.json  the access token; never synced or exported
//	accounts/<id>/bangumi/seen.json     what Bangumi has as watched
//	accounts/<id>/bangumi/collection.json  how far they are with each subject, for 日历
//	accounts/<id>/bangumi/queue/        changes Bangumi hasn't taken yet
//
// Which subject a file is comes from its match with Bangumi, or from its
// TMDB ID through the table of package bangumi. What isn't certain is left
// out. The sittings are Trakt's (trakt.go): an episode counts from 80 %.

const bgmEvery = 6 * time.Hour

// BangumiState is what the settings page shows.
type BangumiState struct {
	User    string `json:"user"` // "" while nobody is signed in
	Lost    bool   `json:"lost,omitempty"`
	Syncing bool   `json:"syncing,omitempty"`
	Synced  int64  `json:"synced,omitempty"` // unix ms
	Error   string `json:"error,omitempty"`
	Servers bool   `json:"servers"` // media servers' episodes are marked too
}

// BangumiEvent tells the pages the state.
var BangumiEvent = mygo.NewEvent[BangumiState]("myplayergo:bangumi")

type bgmAccount struct {
	Token     string `json:"token"`
	User      string `json:"user"` // in addresses
	Name      string `json:"name"`
	Lost      bool   `json:"lost,omitempty"`
	NoServers bool   `json:"noServers,omitempty"`
	Synced    int64  `json:"synced,omitempty"`
}

// bgmRef is an episode of a subject, or a film (Ep 0). Loose: the number may
// be one counted on from the seasons before.
type bgmRef struct {
	Subject int  `json:"subject"`
	Ep      int  `json:"ep,omitempty"`
	Loose   bool `json:"loose,omitempty"`
}

func (r bgmRef) key() string { return fmt.Sprintf("%d/%d", r.Subject, r.Ep) }

func (r bgmRef) find(eps []bangumi.Episode) int {
	if r.Loose {
		return bangumi.Find(eps, r.Ep)
	}
	return bangumi.Nth(eps, r.Ep)
}

// bgmSeen is what the user has watched of the subjects that files here are of.
type bgmSeen struct {
	Subjects map[int]bgmSubject `json:"subjects"`
	// Not are marked as unwatched here though Bangumi has them as watched.
	Not map[string]bool `json:"not,omitempty"`
}

type bgmSubject struct {
	All   bool              `json:"all,omitempty"` // 看过
	Count int               `json:"count,omitempty"`
	Seen  []bangumi.Episode `json:"seen,omitempty"`
}

// bgmCollected is what the user made of a subject.
type bgmCollected struct {
	Kind int `json:"k"`
	Seen int `json:"s,omitempty"` // episodes
	Eps  int `json:"e,omitempty"` // that it has
}

type bgmChange struct {
	Refs []bgmRef `json:"refs"` // of one subject
	On   bool     `json:"on"`
}

type bgmService struct {
	cl     *bangumi.Client
	tables *bangumi.Tables

	mu      sync.Mutex
	busy    int
	sending int // changes on their way
	fail    string

	files sync.Mutex
	round sync.Mutex // one row of requests at a time
}

var (
	bgmOnce sync.Once
	bgmSvc  *bgmService
)

var errBgmLost = errors.New("bangumi: the token no longer holds")

func (a *AppAPI) bgm() *bgmService {
	bgmOnce.Do(func() {
		bgmSvc = &bgmService{
			cl:     &bangumi.Client{HTTP: onlineClient(25 * time.Second)},
			tables: &bangumi.Tables{Dir: filepath.Join(a.store.DataDir, "bangumi"), HTTP: onlineClient(2 * time.Minute)},
		}
		if b := os.Getenv("MPG_BANGUMI"); b != "" && !buildinfo.IsRelease() {
			bgmSvc.cl.API = b // a stand-in, for tests
		}
	})
	return bgmSvc
}

func (a *AppAPI) bgmDir() string { return filepath.Join(a.store.AccountDir(), "bangumi") }

func readBgm(dir string) (acc bgmAccount, ok bool) {
	ok = readJSONFile(filepath.Join(dir, "account.json"), &acc) && acc.Token != ""
	return acc, ok && !acc.Lost
}

// change rewrites the account's file, if somebody is signed in.
func (b *bgmService) change(dir string, f func(acc *bgmAccount)) {
	b.files.Lock()
	defer b.files.Unlock()
	var acc bgmAccount
	if readJSONFile(filepath.Join(dir, "account.json"), &acc) && acc.Token != "" {
		f(&acc)
		_ = writeJSONFile(filepath.Join(dir, "account.json"), acc)
	}
}

func (b *bgmService) seen(dir string) bgmSeen {
	b.files.Lock()
	defer b.files.Unlock()
	var s bgmSeen
	readJSONFile(filepath.Join(dir, "seen.json"), &s)
	return s
}

func (b *bgmService) note(dir string, f func(s *bgmSeen)) {
	b.files.Lock()
	defer b.files.Unlock()
	var s bgmSeen
	readJSONFile(filepath.Join(dir, "seen.json"), &s)
	if s.Subjects == nil {
		s.Subjects = map[int]bgmSubject{}
	}
	if s.Not == nil {
		s.Not = map[string]bool{}
	}
	f(&s)
	if _, err := os.Stat(dir); err != nil {
		return // signed out meanwhile
	}
	if err := writeJSONFile(filepath.Join(dir, "seen.json"), s); err != nil {
		log.Printf("bangumi: %v", err)
	}
}

func (b *bgmService) collection(dir string) map[int]bgmCollected {
	b.files.Lock()
	defer b.files.Unlock()
	var m map[int]bgmCollected
	readJSONFile(filepath.Join(dir, "collection.json"), &m)
	return m
}

func (b *bgmService) setCollection(dir string, f func(m map[int]bgmCollected) map[int]bgmCollected) {
	b.files.Lock()
	defer b.files.Unlock()
	m := map[int]bgmCollected{}
	readJSONFile(filepath.Join(dir, "collection.json"), &m)
	if _, err := os.Stat(dir); err != nil {
		return // signed out meanwhile
	}
	if err := writeJSONFile(filepath.Join(dir, "collection.json"), f(m)); err != nil {
		log.Printf("bangumi: %v", err)
	}
}

// has reports whether r is watched there.
func (s bgmSeen) has(r bgmRef) bool {
	x, ok := s.Subjects[r.Subject]
	return ok && !s.Not[r.key()] && (x.All || r.Ep > 0 && r.find(x.Seen) >= 0)
}

/* ---------- Signing in ---------- */

// BangumiState is the state for the settings page.
func (a *AppAPI) BangumiState() BangumiState {
	b := a.bgm()
	var acc bgmAccount
	readJSONFile(filepath.Join(a.bgmDir(), "account.json"), &acc)
	b.mu.Lock()
	defer b.mu.Unlock()
	return BangumiState{User: acc.Name, Lost: acc.Lost, Synced: acc.Synced, Servers: !acc.NoServers, Syncing: b.busy > 0, Error: b.fail}
}

func (a *AppAPI) bgmTell() {
	BangumiEvent.Broadcast(a.BangumiState())
	a.calendarChanged()
}

// BangumiSignIn signs in with an access token the user made.
func (a *AppAPI) BangumiSignIn(token string) (BangumiState, error) {
	b := a.bgm()
	dir := a.bgmDir()
	token = strings.TrimSpace(token)
	if token == "" || strings.ContainsAny(token, " \t\r\n") {
		return a.BangumiState(), i18n.Error("svc.err.bangumiToken")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	u, err := b.cl.Me(ctx, token)
	switch c := bangumi.Status(err); {
	case c == http.StatusUnauthorized || c == http.StatusForbidden:
		return a.BangumiState(), i18n.Error("svc.err.bangumiToken")
	case err != nil:
		log.Printf("bangumi: sign-in: %v", err)
		return a.BangumiState(), i18n.Error("svc.err.bangumiReach")
	}
	name := u.Nickname
	if name == "" {
		name = u.Username
	}
	b.files.Lock()
	var old bgmAccount
	readJSONFile(filepath.Join(dir, "account.json"), &old)
	if old.User != u.Username {
		_ = os.RemoveAll(filepath.Join(dir, "queue"))
		_ = os.Remove(filepath.Join(dir, "seen.json"))
		_ = os.Remove(filepath.Join(dir, "collection.json"))
	}
	err = writeJSONFile(filepath.Join(dir, "account.json"), bgmAccount{Token: token, User: u.Username, Name: name, NoServers: old.NoServers})
	b.files.Unlock()
	if err != nil {
		return a.BangumiState(), err
	}
	go a.bgmSync(true)
	return a.BangumiState(), nil
}

// BangumiSignOut forgets the token. What is marked as watched stays.
func (a *AppAPI) BangumiSignOut() error {
	b := a.bgm()
	b.files.Lock()
	err := os.RemoveAll(a.bgmDir())
	b.files.Unlock()
	b.mu.Lock()
	b.fail = ""
	b.mu.Unlock()
	a.bgmTell()
	return err
}

// BangumiServers sets whether media servers' episodes are marked too.
func (a *AppAPI) BangumiServers(on bool) {
	a.bgm().change(a.bgmDir(), func(acc *bgmAccount) { acc.NoServers = !on })
	a.bgmTell()
}

/* ---------- Which episode it is ---------- */

func (b *bgmService) ofMeta(m scrape.Meta) (bgmRef, bool) {
	if m.ID <= 0 {
		return bgmRef{}, false
	}
	switch m.Source {
	case "bangumi":
		if m.Kind == "tv" {
			return bgmRef{Subject: m.ID, Ep: m.Episode, Loose: true}, m.Episode > 0
		}
		return bgmRef{Subject: m.ID}, true
	case "tmdb", "nfo":
		return b.ofTMDB(m.Kind == "tv", m.ID, m.Season, m.Episode)
	}
	return bgmRef{}, false
}

func (b *bgmService) ofTMDB(tv bool, id, season, episode int) (bgmRef, bool) {
	if !tv {
		s := b.tables.Get().Film(id)
		return bgmRef{Subject: s}, s > 0
	}
	if episode <= 0 {
		return bgmRef{}, false
	}
	s, n := b.tables.Get().Show(id, season, episode)
	return bgmRef{Subject: s, Ep: n}, s > 0
}

func (b *bgmService) ofServer(o vfs.OutsideItem) (bgmRef, bool) {
	id := func(m map[string]string, k string) int { n, _ := strconv.Atoi(m[k]); return max(n, 0) }
	switch o.Type {
	case "Movie":
		if s := id(o.IDs, "bangumi"); s > 0 {
			return bgmRef{Subject: s}, true
		}
		return b.ofTMDB(false, id(o.IDs, "tmdb"), 0, 0)
	case "Episode":
		if r, ok := b.ofTMDB(true, id(o.Show, "tmdb"), o.Season, o.Episode); ok {
			return r, true
		}
		// A show's Bangumi ID is its first season's.
		s := id(o.Show, "bangumi")
		return bgmRef{Subject: s, Ep: o.Episode}, s > 0 && o.Season == 1 && o.Episode > 0
	}
	return bgmRef{}, false
}

/* ---------- Watched here ---------- */

// bgmWatched marks what req played, once its end was reached. It is counted
// as on its way before this returns (traktFlush waits for it).
func (a *AppAPI) bgmWatched(req mpv.PlayRequest) {
	dir := a.bgmDir()
	acc, ok := readBgm(dir)
	if !ok {
		return
	}
	b := a.bgm()
	b.mu.Lock()
	b.sending++
	b.mu.Unlock()
	go func() {
		defer func() {
			b.mu.Lock()
			b.sending--
			b.mu.Unlock()
		}()
		var r bgmRef
		if srv, ok := a.serverByID(req.ServerID); ok && vfs.IsMediaServer(srv.Protocol) {
			if acc.NoServers || req.ReportItemID == "" {
				return
			}
			o, err := vfs.MediaServerOutside(srv, req.ReportItemID)
			if err != nil {
				return
			}
			r, _ = b.ofServer(o)
		} else {
			p := req.Path
			if req.DisplayPath != "" {
				p = req.DisplayPath
			}
			if m, ok := a.meta().store.Get(req.ServerID + "|" + p); ok {
				r, _ = b.ofMeta(m)
			}
		}
		if r.Subject > 0 {
			a.bgmMark(dir, []bgmRef{r}, true)
		}
	}()
}

func (b *bgmService) idle() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.sending == 0
}

// bgmMark passes marks on. A subject the user has finished stays finished:
// marking an episode of it as unwatched, to see it again, is kept here only.
func (a *AppAPI) bgmMark(dir string, refs []bgmRef, on bool) {
	b := a.bgm()
	bySubject := map[int][]bgmRef{}
	was := b.seen(dir)
	b.note(dir, func(s *bgmSeen) {
		for _, r := range refs {
			if on {
				delete(s.Not, r.key())
			} else if s.has(r) {
				s.Not[r.key()] = true
			}
		}
	})
	var order []int
	for _, r := range refs {
		if !on && (r.Ep == 0 || was.Subjects[r.Subject].All) || slices.Contains(bySubject[r.Subject], r) {
			continue
		}
		if bySubject[r.Subject] == nil {
			order = append(order, r.Subject)
		}
		bySubject[r.Subject] = append(bySubject[r.Subject], r)
	}
	if len(order) == 0 {
		return
	}
	for i, s := range order {
		p := filepath.Join(dir, "queue", fmt.Sprintf("%d-%04d.json", time.Now().UnixNano(), i))
		if err := writeJSONFile(p, bgmChange{Refs: bySubject[s], On: on}); err != nil {
			log.Printf("bangumi: %v", err)
		}
	}
	b.round.Lock()
	err := a.bgmSendKept(dir)
	b.round.Unlock()
	if err != nil {
		log.Printf("bangumi: marks: %v", err)
		if errors.Is(err, errBgmLost) {
			a.bgmTell()
		}
	}
}

func (a *AppAPI) bgmMarkFiles(items []store.WatchedItem, on bool) {
	dir := a.bgmDir()
	if _, ok := readBgm(dir); !ok {
		return
	}
	var refs []bgmRef
	for _, m := range a.metasOf(items) {
		if r, ok := a.bgm().ofMeta(m); ok {
			refs = append(refs, r)
		}
	}
	a.bgmMark(dir, refs, on)
}

func (a *AppAPI) bgmMarkServer(dir string, o vfs.OutsideItem, eps []vfs.OutsideItem, on bool) {
	if acc, ok := readBgm(dir); !ok || acc.NoServers {
		return
	}
	var refs []bgmRef
	for _, x := range append([]vfs.OutsideItem{o}, eps...) {
		if r, ok := a.bgm().ofServer(x); ok {
			refs = append(refs, r)
		}
	}
	a.bgmMark(dir, refs, on)
}

// bgmSendKept sends what waits in the queue. Callers hold b.round.
func (a *AppAPI) bgmSendKept(dir string) error {
	b := a.bgm()
	es, _ := os.ReadDir(filepath.Join(dir, "queue"))
	for _, e := range es {
		p := filepath.Join(dir, "queue", e.Name())
		fi, err := e.Info()
		if err != nil || filepath.Ext(p) != ".json" {
			continue
		}
		var c bgmChange
		if !readJSONFile(p, &c) || len(c.Refs) == 0 || time.Since(fi.ModTime()) > traktKeep {
			_ = os.Remove(p)
			continue
		}
		acc, ok := readBgm(dir)
		if !ok {
			return errBgmLost
		}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
		err = b.send(ctx, acc, c)
		cancel()
		if bangumi.Status(err) == http.StatusUnauthorized {
			b.lost(dir, acc.Token)
			return errBgmLost
		}
		if bangumi.Again(err) {
			return err
		}
		if err != nil {
			log.Printf("bangumi: change dropped: %v", err)
		} else if c.On {
			b.setCollection(dir, func(m map[int]bgmCollected) map[int]bgmCollected {
				if x := m[c.Refs[0].Subject]; c.Refs[0].Ep > 0 && x.Kind != bangumi.Done {
					x.Kind = bangumi.Doing
					m[c.Refs[0].Subject] = x
				}
				return m
			})
			a.calendarChanged()
		}
		_ = os.Remove(p)
		time.Sleep(bangumi.Pace)
	}
	return nil
}

func (b *bgmService) lost(dir, token string) {
	b.change(dir, func(acc *bgmAccount) { acc.Lost = acc.Lost || acc.Token == token })
}

// send makes one change. The subject has to be in the collection before its
// episodes can be marked, and is finished with its last one.
func (b *bgmService) send(ctx context.Context, acc bgmAccount, c bgmChange) error {
	subject := c.Refs[0].Subject
	col, err := b.cl.Collection(ctx, acc.Token, acc.User, subject)
	if err != nil {
		return err
	}
	if c.Refs[0].Ep == 0 {
		if c.On && col.Kind != bangumi.Done {
			return b.cl.SetCollection(ctx, acc.Token, subject, bangumi.Done)
		}
		return nil
	}
	if !c.On && col.Kind == 0 {
		return nil
	}
	eps, err := b.cl.Episodes(ctx, acc.Token, subject, col.Kind != 0)
	if err != nil {
		return err
	}
	var ids []int
	for _, r := range c.Refs {
		if i := r.find(eps); i >= 0 && eps[i].Seen != c.On {
			ids = append(ids, eps[i].ID)
			eps[i].Seen = c.On
		}
	}
	if len(ids) == 0 {
		return nil
	}
	if c.On && col.Kind != bangumi.Doing && col.Kind != bangumi.Done {
		if err := b.cl.SetCollection(ctx, acc.Token, subject, bangumi.Doing); err != nil {
			return err
		}
	}
	if err := b.cl.SetEpisodes(ctx, acc.Token, subject, ids, c.On); err != nil {
		return err
	}
	if c.On && col.Kind != bangumi.Done && !slices.ContainsFunc(eps, func(e bangumi.Episode) bool { return !e.Seen }) {
		return b.cl.SetCollection(ctx, acc.Token, subject, bangumi.Done)
	}
	return nil
}

/* ---------- Watched elsewhere ---------- */

// BangumiSyncNow reads the collection again (立即同步).
func (a *AppAPI) BangumiSyncNow() BangumiState {
	a.bgmSync(true)
	return a.BangumiState()
}

// bgmSync sends what waits and marks the files Bangumi has as watched. whole
// asks for every subject's episodes, not only where their number changed.
func (a *AppAPI) bgmSync(whole bool) {
	b := a.bgm()
	dir := a.bgmDir()
	if _, ok := readBgm(dir); !ok {
		return
	}
	b.round.Lock()
	defer b.round.Unlock()
	b.mu.Lock()
	b.busy++
	b.mu.Unlock()
	a.bgmTell()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Minute)
	defer cancel()
	if err := b.tables.Update(ctx); err != nil {
		log.Printf("bangumi: table: %v", err)
	}
	err := a.bgmSendKept(dir)
	if err == nil {
		err = a.bgmRead(ctx, dir, whole)
	}
	if err == nil {
		b.change(dir, func(acc *bgmAccount) { acc.Synced = time.Now().UnixMilli() })
	} else {
		log.Printf("bangumi: sync: %v", err)
	}
	b.mu.Lock()
	b.busy--
	b.fail = ""
	if err != nil && !errors.Is(err, errBgmLost) {
		b.fail = i18n.T("svc.err.bangumiReach")
	}
	b.mu.Unlock()
	a.bgmTell()
}

func (a *AppAPI) bgmRead(ctx context.Context, dir string, whole bool) error {
	b := a.bgm()
	acc, ok := readBgm(dir)
	if !ok {
		return errBgmLost
	}
	ms := a.meta().store
	keys := ms.Keys()
	here := map[int]bool{} // subjects of files here
	for _, k := range keys {
		if m, ok := ms.Get(k); ok {
			if r, ok := b.ofMeta(m); ok {
				here[r.Subject] = true
			}
		}
	}
	kinds := []int{bangumi.Done, bangumi.Doing, bangumi.OnHold, bangumi.Dropped}
	if len(here) == 0 {
		kinds = []int{bangumi.Doing} // for 日历 alone
	}
	was := b.seen(dir)
	now := map[int]bgmSubject{}
	all := map[int]bgmCollected{}
	for _, kind := range kinds {
		list, err := b.cl.Collections(ctx, acc.Token, acc.User, kind)
		if err == nil {
			err = func() error {
				for _, c := range list {
					all[c.Subject] = bgmCollected{Kind: kind, Seen: c.Seen, Eps: c.About.Eps}
					switch old, known := was.Subjects[c.Subject]; {
					case !here[c.Subject]:
					case kind == bangumi.Done:
						now[c.Subject] = bgmSubject{All: true}
					case c.Seen == 0:
					case known && !whole && !old.All && old.Count == c.Seen:
						now[c.Subject] = old
					default:
						eps, err := b.cl.Episodes(ctx, acc.Token, c.Subject, true)
						if err != nil {
							return err
						}
						eps = slices.DeleteFunc(eps, func(e bangumi.Episode) bool { return !e.Seen })
						now[c.Subject] = bgmSubject{Count: c.Seen, Seen: eps}
						time.Sleep(bangumi.Pace)
					}
				}
				return nil
			}()
		}
		if bangumi.Status(err) == http.StatusUnauthorized {
			b.lost(dir, acc.Token)
			return errBgmLost
		}
		if err != nil {
			return err
		}
	}
	b.setCollection(dir, func(map[int]bgmCollected) map[int]bgmCollected { return all })
	if len(here) == 0 {
		return nil
	}
	b.note(dir, func(s *bgmSeen) { s.Subjects = now })
	if dir == a.bgmDir() { // the account may have been switched
		a.bgmLay(b.seen(dir), keys)
	}
	return nil
}

func (a *AppAPI) bgmLay(seen bgmSeen, keys []string) {
	b := a.bgm()
	a.layWatched(keys, func(m scrape.Meta) int64 {
		if r, ok := b.ofMeta(m); ok && seen.has(r) {
			return 1 // Bangumi doesn't say when
		}
		return 0
	})
}

// bgmMatched marks a file as watched once it is known what it is.
func (a *AppAPI) bgmMatched(key string, m scrape.Meta) {
	dir := a.bgmDir()
	if _, ok := readBgm(dir); !ok {
		return
	}
	b := a.bgm()
	if r, ok := b.ofMeta(m); ok {
		if s := b.seen(dir); s.has(r) {
			a.bgmLay(s, []string{key})
		}
	}
}
