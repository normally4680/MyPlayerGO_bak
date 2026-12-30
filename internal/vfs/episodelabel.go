package vfs

import (
	"fmt"
	"regexp"
	"strconv"
)

var reEpisodeCode = regexp.MustCompile(`(?i)(?:^|[^a-z0-9])s(\d{1,3})[ ._-]?e(\d{1,4})(?:[^0-9]|$)`)

// episodeLabel is "S01E03". A server that doesn't know an episode's number
// gives none (0): the first of names, the file's or the title, that has one
// says it then, and "" is better than S00E00.
func episodeLabel(season, episode int, names ...string) string {
	if episode <= 0 {
		ok := false
		for _, n := range names {
			if m := reEpisodeCode.FindStringSubmatch(fileName(n)); m != nil {
				season, _ = strconv.Atoi(m[1])
				episode, _ = strconv.Atoi(m[2])
				ok = true
				break
			}
		}
		if !ok {
			return ""
		}
	}
	return fmt.Sprintf("S%02dE%02d", season, episode)
}

func mbSourcePath(l []mbSource) string {
	if len(l) == 0 {
		return ""
	}
	return l[0].Path
}
