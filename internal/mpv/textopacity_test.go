package mpv

import (
	"strings"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// The text fades with its outline and shadow; the box behind keeps its own.
func TestTextOpacity(t *testing.T) {
	s := store.SubtitleStyleSettings{TextColor: "#BEBEBE", OutlineColor: "#000000", Outline: true, OutlineWidth: 2, Shadow: true, ShadowOffset: 1}
	opt := func(name string) string {
		for _, o := range textStyleOpts(s, 203) {
			if o[0] == name {
				return o[1]
			}
		}
		return ""
	}
	if opt("sub-color") != "#BEBEBE" || opt("sub-outline-color") != "#000000" || opt("sub-back-color") != "#99000000" {
		t.Errorf("as before: %s %s %s", opt("sub-color"), opt("sub-outline-color"), opt("sub-back-color"))
	}
	if a := renderASS(nil, s); !strings.Contains(a, "&H00BEBEBE") || !strings.Contains(a, "&H66000000") {
		t.Error(a)
	}
	s.TextOpacity = 50
	if opt("sub-color") != "#80BEBEBE" || opt("sub-outline-color") != "#80000000" || opt("sub-back-color") != "#4D000000" {
		t.Errorf("half: %s %s %s", opt("sub-color"), opt("sub-outline-color"), opt("sub-back-color"))
	}
	if a := renderASS(nil, s); !strings.Contains(a, "&H7FBEBEBE") || !strings.Contains(a, "&HB2000000") {
		t.Error(a)
	}
	s.Background, s.BackgroundOpacity = true, 60
	if opt("sub-back-color") != "#99000000" {
		t.Error("the box:", opt("sub-back-color"))
	}
}
