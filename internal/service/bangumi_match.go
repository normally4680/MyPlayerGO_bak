package service

import (
	"fmt"
	"strconv"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// bgmRef is an episode of a subject, or a film (Ep 0). Loose: the number may
// be one counted on from the seasons before.
type bgmRef struct {
	Subject   int  `json:"subject"`
	Ep        int  `json:"ep,omitempty"`
	EpisodeID int  `json:"episodeId,omitempty"`
	Loose     bool `json:"loose,omitempty"`
}

func (r bgmRef) key() string { return fmt.Sprintf("%d/%d", r.Subject, r.Ep) }

func (r bgmRef) find(eps []bangumi.Episode) int {
	if r.Ep <= 0 {
		return -1
	}
	if r.EpisodeID > 0 {
		// A supplied ID must uniquely identify a regular episode with the
		// expected number. Never substitute another episode by number.
		idx := -1
		for i, e := range eps {
			if e.ID != r.EpisodeID {
				continue
			}
			if idx >= 0 || e.Type != 0 || (e.Ep != float64(r.Ep) && e.Sort != float64(r.Ep)) {
				return -1
			}
			idx = i
		}
		return idx
	}
	if r.Loose {
		return bangumi.Find(eps, r.Ep)
	}
	return bangumi.Nth(eps, r.Ep)
}

func (b *bgmService) ofMeta(m scrape.Meta) (bgmRef, bool) {
	if m.ID <= 0 || (m.Kind != "tv" && m.Kind != "movie") {
		return bgmRef{}, false
	}
	switch m.Source {
	case "bangumi":
		if m.Kind == "tv" {
			if m.Season <= 0 || m.Episode <= 0 { // season 0: a special
				return bgmRef{}, false
			}
			return bgmRef{Subject: m.ID, Ep: m.Episode, Loose: true}, true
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
	if season <= 0 || episode <= 0 {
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
		return b.serverEpisode(o)
	}
	return bgmRef{}, false
}

// A missing ID allows other evidence. A malformed explicit ID does not.
func bgmProviderID(ids map[string]string) (int, bool) {
	raw, ok := ids["bangumi"]
	if !ok {
		return 0, true
	}
	n, err := strconv.Atoi(raw)
	return n, err == nil && n > 0 && strconv.Itoa(n) == raw
}

func (b *bgmService) serverEpisode(o vfs.OutsideItem) (bgmRef, bool) {
	if o.Season <= 0 || o.Episode <= 0 {
		return bgmRef{}, false
	}
	ep, epOK := bgmProviderID(o.IDs)
	season, seasonOK := bgmProviderID(o.SeasonIDs)
	show, showOK := bgmProviderID(o.Show)
	if !epOK || !seasonOK || !showOK {
		return bgmRef{}, false
	}
	if o.Season > 1 && season == show {
		season = 0
	}
	tmdb, err := strconv.Atoi(o.Show["tmdb"])
	var r bgmRef
	if err == nil && tmdb > 0 {
		r, _ = b.ofTMDB(true, tmdb, o.Season, o.Episode)
	}
	if r.Subject != 0 {
		// TMDB may put two Bangumi subjects in one season. Trust the split
		// only when the season tag identifies its first part.
		if season != 0 && season != r.Subject {
			first, _ := b.tables.Get().Show(tmdb, o.Season, 1)
			if first != season || r.Ep == o.Episode {
				return bgmRef{}, false
			}
		}
	} else {
		if season == 0 && o.Season == 1 {
			season = show
		}
		if season == 0 {
			return bgmRef{}, false
		}
		r = bgmRef{Subject: season, Ep: o.Episode}
	}
	r.EpisodeID = ep
	return r, true
}
