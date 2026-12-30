package mpv

import (
	"context"
	"os/exec"
	"regexp"
	"runtime"
	"slices"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/sysproc"
)

// The sound's way out: the device and the passthrough chosen in the player
// or the settings are kept (store: AudioDevice, AudioPassthrough) and every
// film starts with them. A device that isn't there leaves the sound to the
// system's own until it is back.

const autoDevice = "auto"

func spdifCodecs() string {
	if runtime.GOOS == "darwin" {
		return "ac3,eac3,dts"
	}
	return "ac3,eac3,dts,dts-hd,truehd"
}

// audioOutArgs starts mpv with the output the settings name.
func audioOutArgs(s store.SoftwareSettings) []string {
	var args []string
	if s.AudioDevice != "" {
		args = append(args, "--audio-device="+s.AudioDevice)
	}
	if s.AudioPassthrough {
		args = append(args, "--audio-spdif="+spdifCodecs())
	}
	if canExclusive && s.AudioExclusive {
		args = append(args, "--audio-exclusive=yes")
	}
	if l := channelLayouts[s.AudioChannels]; l != "" {
		args = append(args, "--audio-channels="+l)
	}
	return args
}

// canExclusive: the sound may take a device for itself, past the system's
// mixer (WASAPI). Nothing else is heard from it meanwhile.
const canExclusive = runtime.GOOS == "windows"

// ApplyExclusive gives mpv 独占模式 as set.
func (c *Controller) ApplyExclusive() {
	on := canExclusive && c.store.Snapshot().Settings.AudioExclusive
	c.mu.Lock()
	c.exclusive, c.exclusiveOff, c.dirty = on, false, true
	c.sound.tries, c.sound.next = 0, time.Time{}
	c.mu.Unlock()
	_ = c.send("set_property", "audio-exclusive", on)
	c.flushNow()
}

// soundWatch brings back the sound mpv gave up. When a device can't be
// opened (another program has it for itself, or it refuses 独占模式), mpv
// drops the track and plays on in silence for good.
type soundWatch struct {
	path  string
	last  int // the track that played
	looks int // in a row without a track
	tries int
	next  time.Time
}

// soundTries: each try holds the picture up for a moment, so they get rarer
// (5, 10, 20 … seconds apart) and end.
const soundTries = 7

// look says whether to choose a track again, and which (0: mpv's choice).
// off: the user chose none.
func (w *soundWatch) look(path string, aid int, tracks []TrackInfo, off bool, now time.Time) (id int, again bool) {
	if path != w.path {
		*w = soundWatch{path: path}
	}
	if aid > 0 {
		// Back, when it lasts: a try that fails shows its track for a moment.
		if w.last, w.looks = aid, 0; now.After(w.next) {
			w.tries = 0
		}
		return 0, false
	}
	if off || !slices.ContainsFunc(tracks, func(t TrackInfo) bool { return t.Type == "audio" }) {
		w.looks = 0
		return 0, false
	}
	if w.looks++; w.looks < 2 || w.tries >= soundTries || now.Before(w.next) {
		return 0, false
	}
	w.next = now.Add(5 * time.Second << w.tries)
	w.tries++
	return w.last, true
}

// watchSound is called about every 0.7 s.
func (c *Controller) watchSound() {
	c.mu.Lock()
	s := &c.snap
	if !s.Running || !s.Playing || s.Loading || s.Image || c.currentReq.BlurayMenu || c.cmdc == nil {
		c.mu.Unlock()
		return
	}
	cc := c.cmdc
	id, again := c.sound.look(s.Path, s.AudioID, s.Tracks, c.soundOff, time.Now())
	share := again && c.exclusive && !c.exclusiveOff
	if share {
		c.exclusiveOff, c.dirty = true, true
	}
	c.mu.Unlock()
	if !again {
		return
	}
	if share {
		_, _ = cc.call(2*time.Second, "set_property", "audio-exclusive", false)
	}
	if id > 0 {
		_, _ = cc.call(2*time.Second, "set_property", "aid", id)
	} else {
		_, _ = cc.call(2*time.Second, "set_property", "aid", "auto")
	}
}

// channelLayouts are the layouts mpv may send for each choice of 声道: the
// first that fits the film, so a stereo film isn't spread over more speakers.
// By itself mpv sends only what the device says it takes, and many a
// receiver behind HDMI or optical says less than it can.
var channelLayouts = map[string]string{"stereo": "stereo", "5.1": "5.1,5.1(side),stereo", "7.1": "7.1,5.1,5.1(side),stereo"}

// IsChannels says whether mode is one ("" leaves it to the device).
func IsChannels(mode string) bool { return mode == "" || channelLayouts[mode] != "" }

// ApplyChannels gives mpv the speakers the settings name.
func (c *Controller) ApplyChannels() {
	mode := c.store.Snapshot().Settings.AudioChannels
	c.mu.Lock()
	c.channelMode, c.dirty = mode, true
	c.mu.Unlock()
	l := channelLayouts[mode]
	if l == "" {
		l = "auto-safe"
	}
	_ = c.send("set_property", "audio-channels", l)
	c.flushNow()
}

// offered leaves out the drivers mpv lists that lead nowhere else; on macOS
// each device comes a second time by AVFoundation, which can't pass through,
// and ALSA's are its plugins (alsa/upmix) unless they name a card
// (alsa/hdmi:CARD=...).
func offered(list []AudioDevice) []AudioDevice {
	return slices.DeleteFunc(list, func(d AudioDevice) bool {
		return d.Name == "openal" || d.Name == "sdl" || strings.HasPrefix(d.Name, "avfoundation/") ||
			strings.HasPrefix(d.Name, "alsa/") && !strings.Contains(d.Name, ":")
	})
}

// deviceFor is the device to play on when want is chosen and list is there.
func deviceFor(want string, list []AudioDevice) string {
	if want == "" || slices.ContainsFunc(list, func(d AudioDevice) bool { return d.Name == want }) {
		return want
	}
	return autoDevice
}

// followDevice goes to the chosen device when it is there, to the system's
// when it isn't. Call with c.mu held.
func (c *Controller) followDevice(s *LiveSnapshot) {
	to := deviceFor(c.wantDevice, s.AudioDevices)
	if to == "" || to == s.AudioDevice || len(s.AudioDevices) == 0 {
		return
	}
	go func() { _ = c.send("set_property", "audio-device", to) }()
}

// UseAudioOutput applies the output the settings name to what plays.
func (c *Controller) UseAudioOutput(device string, passthrough bool) error {
	c.mu.Lock()
	c.wantDevice = device
	delay := c.snap.AudioDelayMs
	to := deviceFor(device, c.snap.AudioDevices)
	c.mu.Unlock()
	if to == "" {
		to = autoDevice
	}
	return c.SetAudioOptions(to, passthrough, delay)
}

var reAudioDevice = regexp.MustCompile(`^\s+'([^']+)' \((.*)\)\s*$`)

func parseAudioDevices(text string) []AudioDevice {
	list := []AudioDevice{}
	for _, l := range strings.Split(text, "\n") {
		if m := reAudioDevice.FindStringSubmatch(strings.TrimRight(l, "\r")); m != nil {
			list = append(list, AudioDevice{Name: m[1], Description: m[2]})
		}
	}
	return offered(list)
}

// AudioOutputs lists the devices there are: as the running player knows
// them, else as mpv finds them.
func (c *Controller) AudioOutputs() []AudioDevice {
	if s := c.Snapshot(); s.Running && len(s.AudioDevices) > 0 {
		return s.AudioDevices
	}
	if c.mpvExe == "" {
		return []AudioDevice{}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, c.mpvExe, append([]string{"--no-config", "--audio-device=help"}, NoMediaControls()...)...)
	sysproc.Background(cmd, true, 0)
	out, _ := cmd.Output()
	return parseAudioDevices(string(out))
}
