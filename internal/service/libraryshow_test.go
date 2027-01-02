package service

import (
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

func TestTagShows(t *testing.T) {
	cases := []struct {
		dir, file, show string
		season          bool
	}{
		{"/TV/Game of Thrones/Season 1", "Game.of.Thrones.S01E01.mkv", "/TV/Game of Thrones", false},
		{"/TV/Game of Thrones/Season 2", "Game.of.Thrones.S02E01.mkv", "/TV/Game of Thrones", false},
		{"/TV/三国演义", "三国演义.S01E01.mkv", "/TV/三国演义", false},
		{"/TV/三国演义", "三国演义.S01E02.mkv", "/TV/三国演义", false},
		{"/TV/Show.S02.1080p.WEB-DL", "Show.S02E01.1080p.mkv", "/TV/Show.S02.1080p.WEB-DL", true},
		{"/TV/Show.S02.1080p.WEB-DL", "Show.S02E02.1080p.mkv", "/TV/Show.S02.1080p.WEB-DL", true},
		{"/TV/Mixed", "Alpha.S01E01.mkv", "", false},
		{"/TV/Mixed", "Beta.S01E01.mkv", "", false},
		{"/TV/Inception (2010)", "Inception.2010.mkv", "", false},
		{"/TV", "Loose.S01E01.mkv", "", false},
		{"/TV", "Loose.S01E02.mkv", "", false},
	}
	var items []vfs.MediaItem
	for _, c := range cases {
		items = append(items, vfs.MediaItem{ServerID: "nas", LibraryPath: "/TV", Dir: c.dir, Path: "smb://nas" + c.dir + "/" + c.file})
	}
	tagShows(items)
	for i, c := range cases {
		if items[i].ShowPath != c.show || items[i].ShowSeason != c.season {
			t.Errorf("%s/%s: show %q season %v, want %q %v", c.dir, c.file, items[i].ShowPath, items[i].ShowSeason, c.show, c.season)
		}
	}
	// A shortcut's library root is "/": its own folders are the shows.
	local := []vfs.MediaItem{
		{ServerID: "local", ShortcutID: "sc", LibraryPath: `D:\TV`, Dir: "/Dark/Season 1", Path: `D:\TV\Dark\Season 1\Dark.S01E01.mkv`},
		{ServerID: "local", ShortcutID: "sc", LibraryPath: `D:\TV`, Dir: "/", Path: `D:\TV\Film.2010.mkv`},
	}
	tagShows(local)
	if local[0].ShowPath != "/Dark" || local[1].ShowPath != "" {
		t.Errorf("local: %q %q", local[0].ShowPath, local[1].ShowPath)
	}
}

func TestMatchedAgain(t *testing.T) {
	tv := func(season, episode int) scrape.Meta {
		return scrape.Meta{Source: "tmdb", Kind: "tv", ID: 1, Season: season, Episode: episode}
	}
	chosen := tv(1, 2)
	chosen.Locked = true
	beside := tv(1, 2)
	beside.Source = "nfo"
	for _, c := range []struct {
		name, file string
		m          scrape.Meta
		want       bool
	}{
		{"a special taken for episode 2", "/tv/Show/Show.S00E02.mkv", tv(1, 2), true},
		{"by its folder", "/tv/Show/Specials/02.mkv", tv(1, 2), true},
		{"right by now", "/tv/Show/Show.S00E02.mkv", tv(0, 2), false},
		{"an episode", "/tv/Show/Show.S01E02.mkv", tv(1, 2), false},
		{"chosen by the user", "/tv/Show/Show.S00E02.mkv", chosen, false},
		{"from its NFO", "/tv/Show/Show.S00E02.mkv", beside, false},
		{"another number", "/tv/Show/Show.S00E02.mkv", tv(1, 7), false},
	} {
		if got := wasEpisodeOne(c.m, c.file); got != c.want {
			t.Errorf("%s: %v", c.name, got)
		}
	}
}

// Files in a Specials folder are among those looked at.
func TestTagShowsSpecials(t *testing.T) {
	items := []vfs.MediaItem{
		{ServerID: "s", LibraryPath: "/tv", Dir: "/tv/Show/Season 1", Path: "/tv/Show/Season 1/Show.S01E01.mkv"},
		{ServerID: "s", LibraryPath: "/tv", Dir: "/tv/Show/Season 1", Path: "/tv/Show/Season 1/Show.S01E02.mkv"},
		{ServerID: "s", LibraryPath: "/tv", Dir: "/tv/Show/Specials", Path: "/tv/Show/Specials/Show.S00E01.mkv"},
	}
	if eps := tagShows(items); len(eps) != 3 {
		t.Errorf("%v", eps)
	}
}
