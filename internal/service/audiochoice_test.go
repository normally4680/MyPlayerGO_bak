package service

import (
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func TestAudioPick(t *testing.T) {
	tr := func(id int, title, lang, codec, ch string) mpv.TrackInfo {
		return mpv.TrackInfo{ID: id, Type: "audio", Title: title, Lang: lang, Codec: codec, Channels: ch}
	}
	ep := []mpv.TrackInfo{{ID: 1, Type: "sub", Lang: "cmn"}, tr(1, "", "yue", "aac", "stereo"), tr(2, "", "vi", "aac", "stereo"), tr(3, "", "cmn", "aac", "stereo")}
	dub := []mpv.TrackInfo{tr(1, "国语", "chi", "ac3", "5.1"), tr(2, "粤语", "chi", "ac3", "5.1"), tr(3, "Commentary", "eng", "aac", "stereo"), tr(4, "", "eng", "truehd", "7.1"), tr(5, "", "eng", "ac3", "5.1")}
	bare := []mpv.TrackInfo{tr(1, "", "", "aac", "stereo"), tr(2, "", "", "aac", "stereo")}
	for _, c := range []struct {
		name   string
		w      subChoice
		tracks []mpv.TrackInfo
		want   int
	}{
		{"by language", subChoice{Lang: "cmn", Codec: "eac3", Channels: "5.1"}, ep, 3},
		{"by title", subChoice{Lang: "chi", Title: "粤语", Codec: "ac3", Channels: "5.1"}, dub, 2},
		{"the same format", subChoice{Lang: "eng", Codec: "ac3", Channels: "5.1"}, dub, 5},
		{"another language", subChoice{Lang: "jpn"}, dub, -1},
		{"its title, another language", subChoice{Lang: "jpn", Title: "commentary"}, dub, -1},
		{"by its place", subChoice{Codec: "aac", Channels: "stereo", Nth: 2, Of: 2}, bare, 2},
		{"another layout", subChoice{Codec: "aac", Channels: "stereo", Nth: 2, Of: 3}, bare, -1},
		{"a place among named ones", subChoice{Codec: "aac", Channels: "stereo", Nth: 3, Of: 3}, ep, -1},
		{"nothing to tell it by", subChoice{Codec: "aac", Channels: "stereo"}, ep, -1},
	} {
		if got := audioPick(c.w, c.tracks); got != c.want {
			t.Errorf("%s: track %d, want %d", c.name, got, c.want)
		}
	}
}

// What was picked is looked for with each new file of the show, also with the
// subtitles' memory switched off; switched off itself, nothing is.
func TestAudioChoiceStart(t *testing.T) {
	a := newTestAPI(t)
	one, two, other := `D:\tv\Show\Show.S01E01.mkv`, `D:\tv\Show\Show.S01E02.mkv`, `D:\film\Ran.1985.mkv`
	writeChoices(a.audioChoiceFile(), map[string]subChoice{fileSubKey(one): {Lang: "cmn", At: 1}})
	start := func(p string) (*subChoice, string) {
		sub := a.subChoiceStart(mpv.PlayRequest{Path: p, DisplayPath: p})
		subChoices.Lock()
		defer subChoices.Unlock()
		return subChoices.audio, sub
	}
	if w, sub := start(two); w == nil || w.Lang != "cmn" || sub != "auto" {
		t.Errorf("the next episode: %+v, subtitle %q", w, sub)
	}
	if w, _ := start(other); w != nil {
		t.Errorf("another film: %+v", w)
	}
	set := func(sub, audio bool) {
		st := a.store.Snapshot().Settings
		st.SubChoiceOff, st.AudioChoiceOff = sub, audio
		if err := a.store.Update(func(s *store.State) { s.Settings = st }); err != nil {
			t.Fatal(err)
		}
	}
	set(true, false)
	if w, sub := start(two); w == nil || sub != "" {
		t.Errorf("without the subtitles': %+v, %q", w, sub)
	}
	set(false, true)
	if w, sub := start(two); w != nil || sub != "auto" {
		t.Errorf("switched off: %+v, %q", w, sub)
	}
}
