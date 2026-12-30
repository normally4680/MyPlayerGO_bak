package service

import (
	"errors"
	"math"
	"slices"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// volumeSaveAfter: a slider sends many volumes; the one it stops at is kept.
const volumeSaveAfter = 800 * time.Millisecond

var volumeSaver struct {
	sync.Mutex
	t *time.Timer
}

// rememberVolume keeps the volume for the next film. Turned all the way
// down it isn't: the next film would seem to have no sound.
func (a *AppAPI) rememberVolume(vol float64) {
	v := int(math.Round(min(150, vol)))
	volumeSaver.Lock()
	defer volumeSaver.Unlock()
	if volumeSaver.t != nil {
		volumeSaver.t.Stop()
	}
	if v < 1 {
		return
	}
	volumeSaver.t = time.AfterFunc(volumeSaveAfter, func() {
		if a.store.Snapshot().Settings.PlayerVolume != v {
			_ = a.store.Update(func(st *store.State) { st.Settings.PlayerVolume = v })
			a.playerSetting()
		}
	})
}

var speedSaver struct {
	sync.Mutex
	t *time.Timer
}

// rememberSpeed keeps the speed for the next films, as the volume above, while
// 记住播放速度 is on. That of music and live TV isn't kept.
func (a *AppAPI) rememberSpeed(speed float64) {
	speedSaver.Lock()
	defer speedSaver.Unlock()
	if speedSaver.t != nil {
		speedSaver.t.Stop()
	}
	if !mpv.SpeedKept(a.mpv.CurrentRequest()) {
		return
	}
	speedSaver.t = time.AfterFunc(volumeSaveAfter, func() {
		if s := a.store.Snapshot().Settings; s.RememberSpeed && s.PlayerSpeed != speed {
			_ = a.store.Update(func(st *store.State) { st.Settings.PlayerSpeed = speed })
			a.playerSetting()
		}
	})
}

// speedNow is the speed of the film playing (0 without one): what 记住播放速度
// begins with when it is switched on.
func (a *AppAPI) speedNow() float64 {
	if !a.mpv.IsRunning() || !mpv.SpeedKept(a.mpv.CurrentRequest()) {
		return 0
	}
	return a.mpv.Snapshot().Speed
}

// MpvSetLeveling changes 音量均衡: "", "on" or "strong".
func (a *AppAPI) MpvSetLeveling(mode string) error {
	if !mpv.IsLeveling(mode) {
		return errors.New("unknown leveling")
	}
	err := a.store.Update(func(st *store.State) { st.Settings.AudioLeveling = mode })
	a.playerSetting()
	a.mpv.ApplyLeveling()
	return err
}

// MpvSetChannels changes 声道: "", "stereo", "5.1" or "7.1".
func (a *AppAPI) MpvSetChannels(mode string) error {
	if !mpv.IsChannels(mode) {
		return errors.New("unknown channels")
	}
	err := a.store.Update(func(st *store.State) { st.Settings.AudioChannels = mode })
	a.playerSetting()
	a.mpv.ApplyChannels()
	return err
}

// AudioOutput is where the sound goes: Device is mpv's name for it ("" the
// system's own), Name what people call it.
type AudioOutput struct {
	Device      string            `json:"device"`
	Name        string            `json:"name"`
	Passthrough bool              `json:"passthrough"`
	Exclusive   bool              `json:"exclusive"`
	Devices     []mpv.AudioDevice `json:"devices"`
}

// AudioOutputs is the choice and what there is to choose from.
func (a *AppAPI) AudioOutputs() AudioOutput {
	s := a.store.Snapshot().Settings
	out := AudioOutput{Device: s.AudioDevice, Name: s.AudioDeviceName, Passthrough: s.AudioPassthrough, Exclusive: s.AudioExclusive, Devices: a.mpv.AudioOutputs()}
	out.Devices = slices.DeleteFunc(slices.Clone(out.Devices), func(d mpv.AudioDevice) bool { return d.Name == "auto" })
	return out
}

// SetAudioOutput keeps the choice and plays by it.
func (a *AppAPI) SetAudioOutput(device string, passthrough bool) error {
	if device == "auto" {
		device = ""
	}
	name := ""
	if device != "" {
		if old := a.store.Snapshot().Settings; old.AudioDevice == device {
			name = old.AudioDeviceName
		}
		for _, d := range a.mpv.AudioOutputs() {
			if d.Name == device {
				name = d.Description
			}
		}
	}
	err := a.store.Update(func(st *store.State) {
		st.Settings.AudioDevice, st.Settings.AudioDeviceName, st.Settings.AudioPassthrough = device, name, passthrough
	})
	a.playerSetting()
	if a.mpv.IsRunning() {
		return a.mpv.UseAudioOutput(device, passthrough)
	}
	return err
}

// SetAudioExclusive turns 独占模式 on or off (Windows).
func (a *AppAPI) SetAudioExclusive(on bool) error {
	err := a.store.Update(func(st *store.State) { st.Settings.AudioExclusive = on })
	a.playerSetting()
	if a.mpv.IsRunning() {
		a.mpv.ApplyExclusive()
	}
	return err
}

// PlayerLoopAB sets the loop's points in seconds (-1: none).
func (a *AppAPI) PlayerLoopAB(from, to float64) error { return a.mpv.SetLoopAB(from, to) }

// sleepSvc stops playback later: at a time, or once the file ends.
var sleepSvc struct {
	sync.Mutex
	t *time.Timer
}

// PlayerSleep stops playback in minutes, at the file's end (-1), or never (0).
func (a *AppAPI) PlayerSleep(minutes int) {
	sleepSvc.Lock()
	defer sleepSvc.Unlock()
	if sleepSvc.t != nil {
		sleepSvc.t.Stop()
		sleepSvc.t = nil
	}
	at := int64(0)
	if minutes > 0 {
		d := time.Duration(min(minutes, 24*60)) * time.Minute
		at = time.Now().Add(d).UnixMilli()
		sleepSvc.t = time.AfterFunc(d, a.sleepNow)
	}
	a.mpv.SetSleep(at, minutes < 0)
}

func (a *AppAPI) sleepNow() {
	a.mpv.SetSleep(0, false)
	a.closePlayerWindow()
}
