package store

import (
	"maps"
	"slices"
	"time"
)

// VrExtensionID is VR 全景播放's extension id.
const VrExtensionID = "ext-vr-player"

// VrExtension is the built-in VR panoramic playback switch (off by default).
func VrExtension() ExtensionItem {
	return ExtensionItem{
		ID:        VrExtensionID,
		Name:      "VR 全景播放",
		Category:  "interact",
		Version:   "1.0",
		Size:      "内置",
		Author:    "MyPlayerGO / mpv360",
		Installed: true,
		Enabled:   false,
		Tag:       "180° / 360°",
		Kind:      "builtin",
	}
}

// VrSavedMode is the VR projection mode remembered for one file.
type VrSavedMode struct {
	Enabled    bool    `json:"enabled"`
	Geometry   string  `json:"geometry"`
	Stereo     string  `json:"stereo,omitempty"`
	Eye        string  `json:"eye,omitempty"`
	FisheyeFov float64 `json:"fisheyeFov,omitempty"`
	// At is when it was chosen (Unix ms): the oldest make room.
	At int64 `json:"at,omitempty"`
}

// vrMemoryMax is how many files' VR modes are remembered.
const vrMemoryMax = 500

// SetVrMemory replaces one file's remembered VR mode (nil forgets it).
func (s *State) SetVrMemory(key string, m *VrSavedMode) {
	if key == "" {
		return
	}
	next := maps.Clone(s.VrMemory)
	if next == nil {
		next = map[string]VrSavedMode{}
	}
	if m == nil {
		delete(next, key)
	} else {
		v := *m
		v.At = time.Now().UnixMilli()
		next[key] = v
		for len(next) > vrMemoryMax {
			oldest := ""
			for k, x := range next {
				if k != key && (oldest == "" || x.At < next[oldest].At) {
					oldest = k
				}
			}
			delete(next, oldest)
		}
	}
	s.VrMemory = next
}

func ensureVrExtension(st *State) {
	if idx := slices.IndexFunc(st.Extensions, func(e ExtensionItem) bool { return e.ID == VrExtensionID }); idx >= 0 {
		st.Extensions[idx].Installed = true
		st.Extensions[idx].Kind = "builtin"
	} else {
		st.Extensions = append(st.Extensions, VrExtension())
	}
}
