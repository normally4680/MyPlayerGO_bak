package mpv

import (
	"encoding/json"
	"slices"
	"strings"
	"time"
)

// A device that doesn't take a format passed through leaves mpv without
// sound output, and mpv 0.42 then waits for ever: the film stays at its first
// frame, still loading, until somebody seeks. The watch looks for that and
// takes the format out of the list, whereupon mpv decodes it and plays on.
// The others are still passed through (optical takes AC3 and DTS only).

// spdifFormats are mpv's sample formats and the codec each comes from.
var spdifFormats = map[string]string{"spdif-ac3": "ac3", "spdif-eac3": "eac3", "spdif-dts": "dts", "spdif-dtshd": "dts-hd", "spdif-truehd": "truehd"}

// spdifWithout is the list of codecs passed through, less the refused ones.
// With dts-hd in it mpv passes plain DTS through as well, so that goes with
// dts; a device may still take DTS that refuses dts-hd.
func spdifWithout(refused []string) string {
	l := slices.DeleteFunc(strings.Split(spdifCodecs(), ","), func(c string) bool {
		return slices.Contains(refused, c) || c == "dts-hd" && slices.Contains(refused, "dts")
	})
	return strings.Join(l, ",")
}

// spdifWatch is what the last look saw: a second one alike means stuck.
type spdifWatch struct {
	refused []string // by the device in use
	seen    string
}

// next takes one look: the sample format the sound has, and whether there is
// an output for it. It returns the codec to give up, or "".
func (w *spdifWatch) next(format string, output bool) string {
	codec := spdifFormats[format]
	if output || codec == "" || slices.Contains(w.refused, codec) {
		w.seen = ""
		return ""
	}
	if w.seen != codec {
		w.seen = codec
		return ""
	}
	w.seen = ""
	w.refused = append(w.refused, codec)
	return codec
}

// watchSpdif is called about every 0.7 s. mpv opens an output within one
// step and answers nothing meanwhile, so a slow device isn't mistaken.
func (c *Controller) watchSpdif() {
	c.mu.Lock()
	on := c.passthrough && c.snap.Running && c.snap.Playing
	cc := c.cmdc
	c.mu.Unlock()
	if !on || cc == nil || !c.spdifBusy.CompareAndSwap(false, true) {
		return
	}
	defer c.spdifBusy.Store(false)
	_, err := cc.call(time.Second, "get_property", "current-ao")
	output := err == nil
	format := ""
	if !output {
		raw, err := cc.call(time.Second, "get_property", "audio-params/format")
		if err == nil {
			_ = json.Unmarshal(raw, &format)
		}
	}
	c.mu.Lock()
	give := c.spdif.next(format, output)
	list := spdifWithout(c.spdif.refused)
	c.mu.Unlock()
	if give != "" {
		_, _ = cc.call(2*time.Second, "set_property", "audio-spdif", list)
	}
}
