package service

import (
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// Only Bangumi requires the season's own IDs. Fetch each season once per
// manual batch, keeping the lookup out of Trakt-only playback.
func fillBgmSeasons(srv store.MountServer, eps []vfs.OutsideItem) {
	type key struct {
		show, id string
		number   int
	}
	cache := make(map[key]map[string]string)
	for i := range eps {
		e := &eps[i]
		if e.Type != "Episode" || e.SeasonID == "" || e.SeasonIDs != nil {
			continue
		}
		k := key{e.ShowID, e.SeasonID, e.Season}
		ids, ok := cache[k]
		if !ok {
			ids, _ = vfs.MediaServerSeasonIDs(srv, k.id, k.show, k.number)
			cache[k] = ids
		}
		e.SeasonIDs = ids
	}
}

func bgmWithSeason(srv store.MountServer, o vfs.OutsideItem) vfs.OutsideItem {
	eps := []vfs.OutsideItem{o}
	fillBgmSeasons(srv, eps)
	return eps[0]
}
