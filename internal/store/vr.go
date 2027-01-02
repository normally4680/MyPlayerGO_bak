package store

import (
	"maps"
	"slices"
	"time"
)

// VrExtensionID is VR 全景播放's extension id.
const VrExtensionID = "ext-vr-player"

// VrExtension is VR 全景播放 (a download: the projection's shader).
func VrExtension() ExtensionItem {
	return ExtensionItem{
		ID:        VrExtensionID,
		Name:      "VR 全景播放",
		Category:  "interact",
		Version:   "1.0",
		Author:    "MyPlayerGO / mpv360",
		Installed: false,
		Enabled:   true,
		Tag:       "180° / 360°",
		Kind:      "download",
	}
}

// VrSavedMode is the VR projection mode remembered for one file.
type VrSavedMode struct {
	Enabled    bool    `json:"enabled"`
	Geometry   string  `json:"geometry"`
	Stereo     string  `json:"stereo,omitempty"`
	Eye        string  `json:"eye,omitempty"`
	FisheyeFov float64 `json:"fisheyeFov,omitempty"`
	// While shown flat: what it was before.
	LastGeometry string `json:"lastGeometry,omitempty"`
	LastStereo   string `json:"lastStereo,omitempty"`
	LastEye      string `json:"lastEye,omitempty"`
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
	if !slices.ContainsFunc(st.Extensions, func(e ExtensionItem) bool { return e.ID == VrExtensionID }) {
		st.Extensions = append(st.Extensions, VrExtension())
	}
}
