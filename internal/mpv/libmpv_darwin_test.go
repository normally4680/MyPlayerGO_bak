//go:build darwin

package mpv

import (
	"slices"
	"strings"
	"testing"
)

func TestHwdecCodecsOnIntel(t *testing.T) {
	args := hwdecCodecArgsFor("amd64", false)
	if len(args) != 1 {
		t.Fatal(args)
	}
	name, val, ok := parseOptionArg(args[0])
	l := strings.Split(val, ",")
	if !ok || name != "hwdec-codecs" || slices.Contains(l, "vp9") || !slices.Contains(l, "h264") || !slices.Contains(l, "hevc") {
		t.Error(args)
	}
	if a := append(hwdecCodecArgsFor("amd64", true), hwdecCodecArgsFor("arm64", false)...); len(a) != 0 {
		t.Errorf("Apple silicon: %v", a)
	}
}
