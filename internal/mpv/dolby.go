package mpv

// Dolby Vision on a display in Dolby Vision mode (Windows). Such a display is
// switched to HDR10 as soon as a program describes its picture with HDR10
// metadata, so our mpv leaves that out (--d3d11-hdr-metadata). A Dolby Vision
// film is then mapped to the display by the Dolby Vision Extensions installed
// in Windows, as Windows' own player does it: mpv's filter dolbyvision hands
// the frames over (build/mpv/windows, build/tools/dolby). What comes back is a
// plain PQ picture that fits the display; everything after it stays as it is.

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sync"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/winx"
)

// Only our build has it: the filter's own words.
const dolbyMarker = "Dolby Vision through an external library"

var dolbyBuild struct {
	once sync.Once
	ok   bool
}

// canKeepDolby reports whether this mpv can leave the metadata out.
func (c *Controller) canKeepDolby() bool {
	if runtime.GOOS != "windows" || c.mpvExe == "" {
		return false
	}
	dolbyBuild.once.Do(func() { dolbyBuild.ok = fileContains(c.mpvExe, []byte(dolbyMarker)) })
	return dolbyBuild.ok
}

// dolbyLib is the library behind the filter, "" when a film can't go there.
func (c *Controller) dolbyLib() string {
	if !c.canKeepDolby() || !winx.DolbyExtension() {
		return ""
	}
	p := filepath.Join(filepath.Dir(c.mpvExe), "dolby", "mpg-dolby.dll")
	if _, err := os.Stat(p); err != nil {
		return ""
	}
	return p
}

func dolbyFilter(lib, monitor string) string {
	return fmt.Sprintf("@mpgdv:dolbyvision=lib=%%%d%%%s:display=%%%d%%%s", len(lib), lib, len(monitor), monitor)
}

// dolbyArgs are mpv's options while the setting is on. The filter stays in
// for every file: what isn't Dolby Vision passes through it.
func (c *Controller) dolbyArgs(on bool, wid uintptr) (args []string, lib, monitor string) {
	if !on || !c.canKeepDolby() {
		return nil, "", ""
	}
	args = []string{"--d3d11-hdr-metadata=no"}
	if lib = c.dolbyLib(); lib != "" {
		monitor = winx.WindowMonitor(wid)
		args = append(args, "--vf="+dolbyFilter(lib, monitor))
	}
	return args, lib, monitor
}

// KeepDolby follows the setting in an open player.
func (c *Controller) KeepDolby(on bool) {
	on = on && c.canKeepDolby()
	c.mu.Lock()
	running, same, wid, had := c.cmdc != nil, c.dolbyOn == on, c.wid, c.dolbyLibIn != ""
	c.mu.Unlock()
	if !running || same {
		return
	}
	lib, monitor := "", ""
	if on {
		lib, monitor = c.dolbyLib(), winx.WindowMonitor(wid)
	}
	c.mu.Lock()
	c.dolbyOn, c.dolbyLibIn, c.dolbyMonitor, c.toneSent = on, lib, monitor, ""
	c.mu.Unlock()
	value := "yes"
	if on {
		value = "no"
	}
	if had {
		_ = c.send("vf", "remove", "@mpgdv")
	}
	_ = c.send("set_property", "d3d11-hdr-metadata", value)
	if lib != "" {
		_ = c.send("vf", "pre", dolbyFilter(lib, monitor))
	}
	c.applyTone()
}

// followMonitor has the film mapped for the display the player is on now.
func (c *Controller) followMonitor() {
	c.mu.Lock()
	lib, had, wid := c.dolbyLibIn, c.dolbyMonitor, c.wid
	c.mu.Unlock()
	if lib == "" {
		return
	}
	now := winx.WindowMonitor(wid)
	if now == "" || now == had {
		return
	}
	c.mu.Lock()
	c.dolbyMonitor = now
	c.mu.Unlock()
	_ = c.send("vf", "remove", "@mpgdv")
	_ = c.send("vf", "pre", dolbyFilter(lib, now))
}

// dolbyMaps reports whether the extension maps the film: its frames then come
// ready for the display. c.mu held.
func (c *Controller) dolbyMaps() bool {
	return c.dolbyLibIn != "" && c.snap.DoviProfile > 0 && c.targetGamma == "pq" && c.snap.HwdecCurrent == "d3d11va"
}
