package service

import (
	"path"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// tagShows marks the episodes among a library scan's files with their
// show's folder (MediaItem.ShowPath), by the rules of showEpisodes: the
// folder above their season folders, or the one they lie in. The home shows
// each such folder as one poster. It also marks the trailers and samples
// kept beside a video (MediaItem.Extra), which the home leaves out. It returns
// the places of the files that are episodes by their names.
func tagShows(items []vfs.MediaItem) (episodes []int) {
	type group struct {
		items    []int
		numbered int
		titles   map[string]bool
		packs    map[string]bool
		named    bool // in season folders
		season   bool
	}
	groups := map[string]*group{}
	guess := make([]scrape.Guess, len(items))
	place := func(key, dir string, i int, named, season bool, pack string) {
		k := key + "\x00" + dir
		g := groups[k]
		if g == nil {
			g = &group{titles: map[string]bool{}, packs: map[string]bool{}}
			groups[k] = g
		}
		g.items = append(g.items, i)
		g.named = g.named || named
		g.season = season
		if pack != "" {
			g.packs[pack] = true
		}
		if guess[i].Episode > 0 {
			g.numbered++
			if t := scrape.TitleKey(guess[i].Title); t != "" {
				g.titles[t] = true
			}
		}
	}
	source := func(m *vfs.MediaItem) string {
		return m.ServerID + "\x00" + m.ShortcutID + "\x00" + m.LibraryPath
	}
	folder := func(m *vfs.MediaItem) string { return path.Clean("/" + strings.Trim(m.Dir, "/")) }
	extra := make([]bool, len(items))
	videos := map[string][]int{} // by folder
	for i := range items {
		m := &items[i]
		if m.Dir == "" || m.HasBlurayMenu {
			continue
		}
		if extra[i] = scrape.IsExtra(path.Base(strings.ReplaceAll(m.Path, "\\", "/"))); !extra[i] {
			k := source(m) + "\x00" + folder(m)
			videos[k] = append(videos[k], i)
		}
	}
	for _, is := range videos {
		paths := make([]string, len(is))
		for j, i := range is {
			paths[j] = items[i].Path
		}
		for j, g := range scrape.ParseFolder(paths) {
			guess[is[j]] = g
		}
	}
	for i := range items {
		m := &items[i]
		m.Extra = false
		if m.Dir == "" || m.HasBlurayMenu {
			continue
		}
		key, dir := source(m), folder(m)
		if extra[i] {
			m.Extra = len(videos[key+"\x00"+dir]) > 0 ||
				scrape.SidelineFolder(path.Base(dir)) && len(videos[key+"\x00"+path.Dir(dir)]) > 0
			continue
		}
		root := "/"
		if m.ShortcutID == "" && m.LibraryPath != "" {
			root = path.Clean("/" + strings.Trim(m.LibraryPath, "/"))
		}
		if dir == root {
			continue // loose files of the library itself
		}
		up := path.Dir(dir)
		_, pack, isSeason := scrape.SeasonFolder(path.Base(dir))
		switch {
		case isSeason && up != root:
			place(key, up, i, true, false, pack)
		case isSeason:
			place(key, dir, i, true, true, "")
		default:
			place(key, dir, i, false, false, "")
		}
	}
	for k, g := range groups {
		if len(g.packs) > 1 || g.numbered == 0 || g.numbered*2 < len(g.items) ||
			!g.named && (len(g.items) < 2 || len(g.titles) > 1) {
			continue
		}
		dir := k[strings.LastIndex(k, "\x00")+1:]
		for _, i := range g.items {
			items[i].ShowPath, items[i].ShowSeason = dir, g.season
			if guess[i].Kind == "tv" && guess[i].Episode > 0 {
				episodes = append(episodes, i)
			}
		}
	}
	return episodes
}

// tagScan is tagShows for a scan's files. Episodes that were matched as films,
// when their names said less to us, and specials that were matched as the first
// season's are matched again.
func (a *AppAPI) tagScan(items []vfs.MediaItem) {
	eps := tagShows(items)
	if len(eps) == 0 || !a.scrapeOn() || !a.store.Snapshot().Settings.ScrapeAuto {
		return
	}
	ms := a.meta()
	var jobs []scrape.Job
	for _, i := range eps {
		key := items[i].ServerID + "|" + items[i].Path
		if m, ok := ms.store.Get(key); ok && (wasFilm(m) || wasEpisodeOne(m, items[i].Path)) {
			// Once is enough: folders are read again every few minutes.
			if _, done := ms.reasked.LoadOrStore(key, true); done {
				continue
			}
			jobs = append(jobs, scrape.Job{Key: key, Name: path.Base(strings.ReplaceAll(items[i].Path, "\\", "/")), Force: true, Keep: true})
		}
	}
	if len(jobs) > 0 {
		ms.sc.Add(jobs)
	}
}

// wasEpisodeOne: a special ("S00E02") matched by itself as the first season's
// episode of that number, as versions up to 0.2.5 did.
func wasEpisodeOne(m scrape.Meta, file string) bool {
	if m.Kind != "tv" || m.Season != 1 || !ownGuess(m) {
		return false
	}
	g := scrape.ParsePath(file)
	return g.Kind == "tv" && g.Season == 0 && g.Episode > 0 && g.Episode == m.Episode
}

// wasFilm: a match made by itself, as a film. What the user chose, wrote or
// has next to the file stays (ownGuess).
func wasFilm(m scrape.Meta) bool {
	return m.Kind == "movie" && ownGuess(m)
}

func ownGuess(m scrape.Meta) bool {
	return !m.Locked && !m.Custom && !m.Own && m.Source != "nfo" && m.Source != "local" && m.Source != "custom"
}
