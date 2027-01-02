package service

import (
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

func TestBangumiInvalidMeta(t *testing.T) {
	b := &bgmService{}
	for _, m := range []scrape.Meta{
		{Source: "bangumi", ID: 7, Kind: "tv"},
		{Source: "bangumi", ID: 7},
		{Source: "bangumi", ID: 7, Kind: "tv", Season: 0, Episode: 1},
		{Source: "tmdb", ID: 209867, Kind: "tv", Season: 0, Episode: 1},
	} {
		if r, ok := b.ofMeta(m); ok || r.Subject != 0 {
			t.Errorf("%+v: unexpected match %+v, ok=%v", m, r, ok)
		}
	}
}

func TestBangumiLaterSeasonWithoutMapping(t *testing.T) {
	b := &bgmService{tables: &bangumi.Tables{Dir: t.TempDir()}}
	for _, n := range []int{0, 5, 8} {
		item := vfs.OutsideItem{Type: "Episode", Show: map[string]string{"bangumi": "123735"}, Season: 12, Episode: n}
		if r, ok := b.ofServer(item); ok || r.Subject != 0 {
			t.Errorf("S12E%02d returned a first-season reference: %+v, ok=%v", n, r, ok)
		}
	}
}

func TestBangumiSeasonEvidence(t *testing.T) {
	b := &bgmService{tables: &bangumi.Tables{Dir: t.TempDir()}}
	ids := func(id string) map[string]string { return map[string]string{"bangumi": id} }
	show := ids("123735")
	split := map[string]string{"tmdb": "209867", "bangumi": "400602"}
	for _, tc := range []struct {
		name                  string
		show, season, episode map[string]string
		s, e, subject, number int
	}{
		{"first season", show, nil, nil, 1, 5, 123735, 5},
		{"season only", show, ids("126512"), nil, 12, 8, 126512, 8},
		{"copied series ID", show, show, nil, 12, 8, 0, 0},
		{"invalid episode", show, ids("126512"), ids("bad"), 12, 8, 0, 0},
		{"season disagrees without split", split, ids("126512"), nil, 1, 8, 0, 0},
		{"invalid season", split, ids("bad"), nil, 1, 8, 0, 0},
		{"invalid episode with TMDB", split, nil, ids("0"), 1, 8, 0, 0},
		{"special season", split, ids("400602"), nil, 0, 1, 0, 0},
		{"split season", split, ids("400602"), nil, 1, 29, 515759, 1},
		{"conflicting season", split, ids("126512"), nil, 1, 29, 0, 0},
	} {
		r, ok := b.ofServer(vfs.OutsideItem{Type: "Episode", Show: tc.show, SeasonIDs: tc.season, IDs: tc.episode, Season: tc.s, Episode: tc.e})
		if ok != (tc.subject > 0) || r.Subject != tc.subject || r.Ep != tc.number {
			t.Errorf("%s: got %+v, ok=%v", tc.name, r, ok)
		}
	}
}

func TestBangumiExactEpisode(t *testing.T) {
	b := &bgmService{tables: &bangumi.Tables{Dir: t.TempDir()}}
	r, ok := b.ofServer(vfs.OutsideItem{
		Type: "Episode", Season: 1, Episode: 29,
		Show:      map[string]string{"tmdb": "209867", "bangumi": "400602"},
		SeasonIDs: map[string]string{"bangumi": "400602"},
		IDs:       map[string]string{"bangumi": "101"},
	})
	if !ok || r.Subject != 515759 || r.Ep != 1 || r.EpisodeID != 101 {
		t.Fatalf("split with episode ID: %+v, ok=%v", r, ok)
	}
	for _, tc := range []struct {
		name string
		eps  []bangumi.Episode
		want int
	}{
		{"exact ID breaks tie", []bangumi.Episode{{ID: 100, Ep: 1}, {ID: 101, Ep: 1, Sort: 29}}, 1},
		{"different ID", []bangumi.Episode{{ID: 100, Ep: 1}}, -1},
		{"wrong number", []bangumi.Episode{{ID: 101, Ep: 2, Sort: 30}}, -1},
		{"special", []bangumi.Episode{{ID: 101, Type: 1, Ep: 1}}, -1},
		{"duplicate ID", []bangumi.Episode{{ID: 101, Ep: 1}, {ID: 101, Ep: 2}}, -1},
	} {
		if got := r.find(tc.eps); got != tc.want {
			t.Errorf("%s: got %d, want %d", tc.name, got, tc.want)
		}
	}
}
