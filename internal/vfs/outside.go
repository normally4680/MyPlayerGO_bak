package vfs

import (
	"fmt"
	"net/url"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// OutsideItem is a media server's item as others know it: its IDs elsewhere
// ("tmdb", "imdb", "tvdb"), and those of an episode's show.
type OutsideItem struct {
	Type            string // Movie Series Season Episode …
	IDs             map[string]string
	SeasonID        string
	SeasonIDs       map[string]string
	ShowID          string // the show's ID on the server
	Show            map[string]string
	Season, Episode int
}

// MediaServerOutside looks up what an item is called elsewhere.
func MediaServerOutside(srv store.MountServer, itemID string) (OutsideItem, error) {
	if srv.Protocol == "Plex" {
		return plexOutside(srv, itemID)
	}
	if srv.Protocol == Feiniu {
		return fnOutside(srv, itemID)
	}
	var out OutsideItem
	err := mbCall(srv, func(s mbSession) error {
		type item struct {
			Type        string            `json:"Type"`
			SeasonID    string            `json:"SeasonId"`
			SeriesID    string            `json:"SeriesId"`
			Index       int               `json:"IndexNumber"`
			ParentIndex int               `json:"ParentIndexNumber"`
			ProviderIds map[string]string `json:"ProviderIds"`
		}
		get := func(id string) (it item, err error) {
			err = mbGetJSON(srv, s, fmt.Sprintf("%s/Users/%s/Items/%s?Fields=ProviderIds", mbBase(srv), s.userID, url.PathEscape(id)), &it)
			return it, err
		}
		it, err := get(itemID)
		if err != nil {
			return err
		}
		out = OutsideItem{Type: it.Type, IDs: lowerKeys(it.ProviderIds), ShowID: it.SeriesID, SeasonID: it.SeasonID}
		switch it.Type {
		case "Episode":
			out.Season, out.Episode = it.ParentIndex, it.Index
		case "Season":
			out.Season, out.SeasonID, out.SeasonIDs = it.Index, itemID, out.IDs
		case "Series":
			out.ShowID, out.Show = itemID, out.IDs
		}
		if out.Show == nil && it.SeriesID != "" {
			show, err := get(it.SeriesID)
			if err != nil {
				return err
			}
			out.Show = lowerKeys(show.ProviderIds)
		}
		return nil
	})
	return out, err
}

// MediaServerSeasonIDs fetches a season's ProviderIds on demand for
// Emby/Jellyfin and verifies the returned item's type, series and season index.
func MediaServerSeasonIDs(srv store.MountServer, seasonID, seriesID string, season int) (map[string]string, error) {
	if seasonID == "" || seriesID == "" || (srv.Protocol != "Emby" && srv.Protocol != "Jellyfin") {
		return nil, nil
	}
	var ids map[string]string
	err := mbCall(srv, func(s mbSession) error {
		var it struct {
			Type        string            `json:"Type"`
			SeriesID    string            `json:"SeriesId"`
			Index       int               `json:"IndexNumber"`
			ProviderIds map[string]string `json:"ProviderIds"`
		}
		if err := mbGetJSON(srv, s, fmt.Sprintf("%s/Users/%s/Items/%s?Fields=ProviderIds", mbBase(srv), s.userID, url.PathEscape(seasonID)), &it); err != nil {
			return err
		}
		if it.Type != "Season" || it.Index != season {
			return nil
		}
		if it.SeriesID != seriesID {
			return nil
		}
		if len(it.ProviderIds) > 0 {
			ids = lowerKeys(it.ProviderIds)
		}
		return nil
	})
	return ids, err
}

func lowerKeys(m map[string]string) map[string]string {
	out := map[string]string{}
	for k, v := range m {
		out[strings.ToLower(k)] = strings.TrimSpace(v)
	}
	return out
}

func plexOutside(srv store.MountServer, itemID string) (OutsideItem, error) {
	m, err := plexMetaCached(srv, itemID)
	if err != nil {
		return OutsideItem{}, err
	}
	ids := func(m pxMeta) map[string]string {
		out := map[string]string{}
		for _, g := range m.Guid {
			if k, v, ok := strings.Cut(g.ID, "://"); ok {
				out[strings.ToLower(k)] = v
			}
		}
		return out
	}
	out := OutsideItem{Type: plexType(m.Type), IDs: ids(m)}
	switch m.Type {
	case "show":
		out.ShowID, out.Show = itemID, out.IDs
		return out, nil
	case "season":
		out.ShowID, out.Season = string(m.ParentRatingKey), int(m.Index)
	case "episode":
		out.ShowID, out.Season, out.Episode = string(m.GrandparentRatingKey), int(m.ParentIndex), int(m.Index)
	}
	if out.ShowID != "" {
		show, err := plexMetaCached(srv, out.ShowID)
		if err != nil {
			return out, err
		}
		out.Show = ids(show)
	}
	return out, nil
}
