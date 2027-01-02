package service

import (
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// VrPrefsState carries player-side VR extension state and interaction preferences
// embedded in PlayerPrefsState.
type VrPrefsState struct {
	VrExtOn       bool    `json:"vrExtOn"`
	VrInvertMouse bool    `json:"vrInvertMouse,omitempty"`
	VrDefaultFov  float64 `json:"vrDefaultFov,omitempty"`
	VrSensitivity float64 `json:"vrSensitivity,omitempty"`
	VrLimit180    bool    `json:"vrLimit180"`
}

func vrPrefsState(snap store.State) VrPrefsState {
	s := snap.Settings
	fov := s.VrDefaultFov
	if fov < mpv.VrMinFovDeg || fov > mpv.VrMaxFovDeg {
		fov = mpv.VrDefaultFovDeg
	}
	sens := s.VrSensitivity
	if sens < 0.3 || sens > 3.0 {
		sens = 1.0
	}
	return VrPrefsState{
		VrExtOn:       vrExtEnabled(snap),
		VrInvertMouse: s.VrInvertMouse,
		VrDefaultFov:  fov,
		VrSensitivity: sens,
		VrLimit180:    !s.VrLimit180Off,
	}
}

// vrExtEnabled reports whether VR 全景播放 is installed, fits this
// build and is switched on.
func vrExtEnabled(st store.State) bool {
	for _, e := range st.Extensions {
		if e.ID == store.VrExtensionID {
			return e.Installed && e.Enabled && !e.Outdated
		}
	}
	return false
}

// vrMemoryKey returns the stable key for per-file VR mode memory.
// MediaID survives Emby/Jellyfin stream URL and token rotations; paths fall
// back to token-stripped DisplayPath/Path.
func vrMemoryKey(req mpv.PlayRequest) string {
	if req.MediaID != "" {
		return "id:" + req.MediaID
	}
	if req.DisplayPath != "" {
		return store.StripMediaToken(req.DisplayPath)
	}
	if req.Path != "" {
		return store.StripMediaToken(req.Path)
	}
	return ""
}

// detectVrForFile resolves the initial VR mode for a newly opened video:
// user-saved memory wins first (including an explicit "flat" override),
// followed by filename/aspect auto-detection when enabled. on: the extension is.
func (a *AppAPI) detectVrForFile(req mpv.PlayRequest, w, h int) (mode *mpv.VrMode, on bool) {
	st := a.store.Snapshot()
	if !vrExtEnabled(st) {
		return nil, false
	}
	defaultFov := st.Settings.VrDefaultFov
	var found mpv.VrMode
	if !st.Settings.VrAutoDetectOff {
		found = mpv.DetectVrFormat(w, h, req.Title, req.DisplayPath, req.Path, st.Settings.VrKeywords, st.Settings.VrAuto2to1, defaultFov)
	}
	if key := vrMemoryKey(req); key != "" {
		if saved, ok := st.VrMemory[key]; ok {
			m := mpv.DefaultVrMode(defaultFov)
			m.Enabled = saved.Enabled
			m.Geometry = saved.Geometry
			m.Stereo = saved.Stereo
			m.Eye = saved.Eye
			if saved.FisheyeFov > 0 {
				m.FisheyeFov = saved.FisheyeFov
			}
			// A VR film the user watches flat keeps its button and keys.
			m.Detected = saved.Enabled || found.Enabled
			m.Source = "memory"
			if m.Last = (mpv.VrShape{Geometry: saved.LastGeometry, Stereo: saved.LastStereo, Eye: saved.LastEye}); m.Last.Geometry == "" {
				m.Last = found.Shape()
			}
			norm := m.Normalized(defaultFov)
			return &norm, true
		}
	}
	if !found.Enabled {
		return nil, true
	}
	return &found, true
}

// vrExtensionChanged follows the extension's switch in an open player: off,
// the film shows flat again; on, it is looked at as one just opened.
func (a *AppAPI) vrExtensionChanged() {
	if a.mpv == nil {
		return
	}
	if vrExtEnabled(a.store.Snapshot()) {
		_ = a.mpv.DetectVr()
	} else {
		_ = a.mpv.ForgetVr()
	}
	a.emitPlayerPrefs()
}

// MpvSetVrMode updates VR projection mode and, when remember is true (a user
// choice rather than automatic detection), remembers it for the current file.
func (a *AppAPI) MpvSetVrMode(mode mpv.VrMode, remember bool) error {
	if mode.Enabled && !vrExtEnabled(a.store.Snapshot()) {
		return nil
	}
	if remember {
		mode.Source = "user"
	}
	if err := a.mpv.SetVrMode(mode); err != nil {
		return err
	}
	if remember {
		if key := vrMemoryKey(a.mpv.VrFile()); key != "" {
			cur := a.mpv.VrState()
			saved := store.VrSavedMode{
				Enabled:    cur.Enabled,
				Geometry:   cur.Geometry,
				Stereo:     cur.Stereo,
				Eye:        cur.Eye,
				FisheyeFov: cur.FisheyeFov,
			}
			if !cur.Enabled {
				saved.LastGeometry, saved.LastStereo, saved.LastEye = cur.Last.Geometry, cur.Last.Stereo, cur.Last.Eye
			}
			return a.store.Update(func(st *store.State) {
				st.SetVrMemory(key, &saved)
			})
		}
	}
	return nil
}

// MpvSetVrCamera pushes live yaw/pitch/roll/fov updates to mpv.
func (a *AppAPI) MpvSetVrCamera(cam mpv.VrCamera) error {
	return a.mpv.SetVrCamera(cam)
}

// MpvGetVrCamera returns the current live camera angles (used when switching
// between windowed and full-screen overlay surfaces).
func (a *AppAPI) MpvGetVrCamera() mpv.VrCamera {
	return a.mpv.VrCamera()
}

// MpvResetVrCamera recenters yaw/pitch/roll and resets FOV to default.
func (a *AppAPI) MpvResetVrCamera() error {
	return a.mpv.ResetVrCamera()
}

// MpvRedetectVr clears the current file's remembered VR mode and re-runs
// automatic format detection.
func (a *AppAPI) MpvRedetectVr() error {
	if key := vrMemoryKey(a.mpv.VrFile()); key != "" {
		if err := a.store.Update(func(st *store.State) {
			st.SetVrMemory(key, nil)
		}); err != nil {
			return err
		}
	}
	// Reset to 2D first so a non-VR file returns to flat when redetected.
	if err := a.mpv.ForgetVr(); err != nil {
		return err
	}
	return a.mpv.DetectVr()
}

// PlayerSetVrInvertMouse toggles mouse drag/free-look inversion from the player.
func (a *AppAPI) PlayerSetVrInvertMouse(invert bool) error {
	err := a.store.Update(func(st *store.State) {
		st.Settings.VrInvertMouse = invert
	})
	a.emitPlayerPrefs()
	a.playerSetting()
	return err
}

// PlayerSetVrSensitivity updates VR mouse drag/free-look sensitivity (0.3..3.0).
func (a *AppAPI) PlayerSetVrSensitivity(sens float64) error {
	if sens < 0.3 {
		sens = 0.3
	} else if sens > 3.0 {
		sens = 3.0
	}
	err := a.store.Update(func(st *store.State) {
		st.Settings.VrSensitivity = sens
	})
	a.emitPlayerPrefs()
	a.playerSetting()
	return err
}
