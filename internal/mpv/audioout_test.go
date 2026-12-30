package mpv

import (
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func TestAudioDevices(t *testing.T) {
	list := parseAudioDevices("List of detected audio devices:\r\n  'auto' (Autoselect device)\r\n  'wasapi/{1-a}' (扬声器 (Realtek(R) Audio))\r\n  'avfoundation/1-a' (扬声器 (Realtek(R) Audio))\r\n  'openal' (Default (openal))\r\n")
	want := []AudioDevice{{Name: "auto", Description: "Autoselect device"}, {Name: "wasapi/{1-a}", Description: "扬声器 (Realtek(R) Audio)"}}
	if !slices.Equal(list, want) {
		t.Fatalf("%v", list)
	}
	list = append(list, parseAudioDevices("  'alsa' (Default (alsa))\n  'alsa/upmix' (Plugin for channel upmix)\n  'alsa/hdmi:CARD=NVidia,DEV=0' (HDMI)\n")...)
	if len(list) != 4 || list[2].Name != "alsa" || list[3].Name != "alsa/hdmi:CARD=NVidia,DEV=0" {
		t.Errorf("%v", list)
	}
	for _, c := range [][2]string{{"", ""}, {"wasapi/{1-a}", "wasapi/{1-a}"}, {"wasapi/{gone}", "auto"}} {
		if got := deviceFor(c[0], list); got != c[1] {
			t.Errorf("%q: %q, want %q", c[0], got, c[1])
		}
	}
	if a := audioOutArgs(store.SoftwareSettings{}); len(a) != 0 {
		t.Errorf("nothing chosen: %v", a)
	}
	if a := audioOutArgs(store.SoftwareSettings{AudioDevice: "wasapi/x", AudioPassthrough: true}); len(a) != 2 || a[0] != "--audio-device=wasapi/x" {
		t.Errorf("%v", a)
	}
}

// Each choice of 声道 ends in stereo: a stereo film stays one.
func TestChannels(t *testing.T) {
	if a := audioOutArgs(store.SoftwareSettings{AudioChannels: "5.1"}); len(a) != 1 || a[0] != "--audio-channels=5.1,5.1(side),stereo" {
		t.Error(a)
	}
	if a := audioOutArgs(store.SoftwareSettings{AudioChannels: "x"}); len(a) != 0 || IsChannels("x") || !IsChannels("") {
		t.Error("an unknown choice", a)
	}
	for m, l := range channelLayouts {
		if !IsChannels(m) || !strings.HasSuffix(l, "stereo") {
			t.Error(m, l)
		}
	}
}

// A track mpv dropped is chosen again, ever more rarely; one the user turned
// off isn't, nor is a film without sound asked for one.
func TestSoundWatch(t *testing.T) {
	audio := []TrackInfo{{Type: "video", ID: 1}, {Type: "audio", ID: 1}, {Type: "audio", ID: 3}}
	var w soundWatch
	now := time.Unix(1e9, 0)
	look := func(aid int, tr []TrackInfo, off bool) (int, bool) {
		now = now.Add(700 * time.Millisecond)
		return w.look("a.mkv", aid, tr, off, now)
	}
	for range 5 {
		if _, again := look(0, audio[:1], false); again {
			t.Fatal("a silent film")
		}
		if _, again := look(0, audio, true); again {
			t.Fatal("turned off by the user")
		}
	}
	look(3, audio, false)
	if _, again := look(0, audio, false); again {
		t.Fatal("after one look")
	}
	if id, again := look(0, audio, false); !again || id != 3 {
		t.Fatalf("lost: %d %v", id, again)
	}
	n := 1
	for range 3000 { // 35 minutes without a device; each try shows its track once
		if _, again := look(0, audio, false); again {
			n++
			look(3, audio, false)
		}
	}
	if n != soundTries {
		t.Errorf("%d tries", n)
	}
	for range 3 {
		look(3, audio, false)
	}
	look(0, audio, false)
	if _, again := look(0, audio, false); !again {
		t.Error("lost again after it was back")
	}
	w.look("b.mkv", 0, audio, false, now)
	if id, again := w.look("b.mkv", 0, audio, false, now); !again || id != 0 {
		t.Errorf("a film that began without a device: %d %v", id, again)
	}
	if a := audioOutArgs(store.SoftwareSettings{AudioExclusive: true}); len(a) == 1 != canExclusive {
		t.Error(a)
	}
}
