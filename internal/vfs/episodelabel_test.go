package vfs

import "testing"

func TestEpisodeLabel(t *testing.T) {
	for _, c := range []struct {
		season, episode int
		names           []string
		want            string
	}{
		{1, 3, []string{"x S09E09.mkv"}, "S01E03"},
		{0, 2, nil, "S00E02"}, // a special
		{0, 0, []string{"/anime/怪诞小镇/怪诞小镇S01E03.mkv", "怪诞小镇S01E03"}, "S01E03"},
		{0, 0, []string{"", "电脑线圈S01E04"}, "S01E04"},
		{1, 0, []string{`D:\tv\Show.s01.e00.Pilot.mkv`}, "S01E00"},
		{0, 0, []string{"/S01E02/bonus.mkv", "Bonus"}, ""},
		{1, 0, []string{"Trailers1e2"}, ""},
	} {
		if got := episodeLabel(c.season, c.episode, c.names...); got != c.want {
			t.Errorf("%d %d %v: %q, want %q", c.season, c.episode, c.names, got, c.want)
		}
	}
}
