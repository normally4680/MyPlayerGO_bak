package service

import (
	"path/filepath"
	"slices"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
)

// 记住音轨选择: as 记住字幕选择 (subchoice.go), for the audio track picked in the
// player: a film's own, an episode's whole show. Kept in audiochoice.json.

func (a *AppAPI) audioChoiceFile() string {
	return filepath.Join(a.store.DataDir, "audiochoice.json")
}

// audioFit says how well a track is what was picked; 0: it isn't.
func audioFit(w subChoice, t mpv.TrackInfo) int {
	if t.Type != "audio" || w.Lang != "" && t.Lang != "" && !strings.EqualFold(t.Lang, w.Lang) {
		return 0
	}
	title := subTitleOf(t, "")
	sameTitle := title != "" && title == w.Title
	sameLang := w.Lang != "" && strings.EqualFold(t.Lang, w.Lang)
	if !sameTitle && !sameLang {
		return 0
	}
	fit := 1
	for _, x := range []struct {
		ok bool
		n  int
	}{{sameTitle, 16}, {t.External == w.External, 8}, {sameLang, 4}, {t.Channels == w.Channels, 2}, {t.Codec == w.Codec, 1}} {
		if x.ok {
			fit += x.n
		}
	}
	return fit
}

func audioTracks(tracks []mpv.TrackInfo) []mpv.TrackInfo {
	var out []mpv.TrackInfo
	for _, t := range tracks {
		if t.Type == "audio" {
			out = append(out, t)
		}
	}
	return out
}

// audioPick is the track to play for w, -1 to leave the one the player chose.
func audioPick(w subChoice, tracks []mpv.TrackInfo) int {
	if w.Lang == "" && w.Title == "" {
		// Only the place is left to go by, where the tracks are laid out alike.
		l := audioTracks(tracks)
		if w.Nth < 1 || w.Nth > len(l) || w.Of != len(l) {
			return -1
		}
		if t := l[w.Nth-1]; t.Lang == "" && t.Title == "" && t.Codec == w.Codec && t.Channels == w.Channels {
			return t.ID
		}
		return -1
	}
	best, fit := -1, 0
	for _, t := range tracks {
		if f := audioFit(w, t); f > fit {
			best, fit = t.ID, f
		}
	}
	return best
}

// audioChoiceObserve plays what was picked the last time, once its track is
// there. That done, the sound is left alone, and silence always is.
func (a *AppAPI) audioChoiceObserve(s mpv.LiveSnapshot) {
	c := &subChoices
	c.Lock()
	if c.audio == nil || s.Loading || !s.Running || s.Path != c.path || s.AudioID <= 0 {
		c.Unlock()
		return
	}
	id := audioPick(*c.audio, s.Tracks)
	if id == s.AudioID || time.Now().After(c.until) {
		c.audio = nil
	}
	if id < 0 || c.audio == nil || c.audioAsked == id {
		c.Unlock()
		return
	}
	c.audioAsked = id
	c.Unlock()
	_ = a.mpv.SetTrack("audio", id)
}

// audioChoiceKeep remembers track id as picked by the user. No sound at all is
// for now only.
func (a *AppAPI) audioChoiceKeep(id int) {
	s := a.mpv.Snapshot()
	c := &subChoices
	c.Lock()
	defer c.Unlock()
	c.audio = nil
	if len(c.keys) == 0 || s.Path != c.path || id <= 0 || a.store.Snapshot().Settings.AudioChoiceOff {
		return
	}
	l := audioTracks(s.Tracks)
	i := slices.IndexFunc(l, func(t mpv.TrackInfo) bool { return t.ID == id })
	if i < 0 {
		return
	}
	t := l[i]
	m := readChoices(a.audioChoiceFile())
	m[c.keys[0]] = subChoice{External: t.External, Lang: t.Lang, Title: subTitleOf(t, ""), Codec: t.Codec, Channels: t.Channels, Nth: i + 1, Of: len(l), At: time.Now().Unix()}
	writeChoices(a.audioChoiceFile(), m)
}
