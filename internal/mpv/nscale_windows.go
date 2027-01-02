package mpv

import (
	"context"
	"fmt"
	"os/exec"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/nscale"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/sysproc"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/winx"
)

// Direct3D's compiler takes two to seven seconds for the full model, and mpv
// compiles where it draws: the picture would stand still for that long. So
// another mpv, in a window that is never shown, draws one empty frame of the
// same kind with it first. That puts the result into mpv's shader cache, where
// the player finds it.

// compileNScale returns when that is done, or given up: the player then
// compiles for itself. cache is the player's own shader cache, "" for mpv's
// usual one.
func (c *Controller) compileNScale(p nscale.Plan, path string, pic nscalePicture, cache string) {
	if c.mpvExe == "" {
		return
	}
	shown := p.Shown
	if pic.Rotate%180 != 0 {
		// The empty frame isn't turned.
		pic.Rotate = 0
	}
	host, err := winx.NewHiddenHost(shown.W, shown.H)
	if err != nil {
		return
	}
	defer host.Close()
	pipe, cleanup := ipcAddress("nscale", time.Now().UnixNano())
	defer cleanup()
	ctx, cancel := context.WithTimeout(context.Background(), 40*time.Second)
	defer cancel()
	args := nscaleCompileArgs(p, path, pic, pipe, host.HWND())
	if cache != "" {
		args = append([]string{"--gpu-shader-cache-dir=" + cache}, args...)
	}
	cmd := exec.CommandContext(ctx, c.mpvExe, args...)
	sysproc.Background(cmd, true, sysproc.BelowNormalPriority)
	if err := sysproc.StartTied(sysproc.Tied(cmd)); err != nil {
		return
	}
	defer func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	}()
	f, err := dialStarted(pipe, 6*time.Second, cmd)
	if err != nil {
		return
	}
	cc := newCmdConn(f)
	defer cc.close()
	var drawn time.Time
	for ctx.Err() == nil {
		// (The answer waits for the frame being drawn, and so for the compiler.)
		raw, err := cc.call(30*time.Second, "get_property", "vo-passes")
		if runs, _ := nscalePasses(raw); err == nil && runs {
			_, _ = cc.call(2*time.Second, "quit")
			return
		}
		if _, ended := exitCode(cmd.Process); ended {
			return
		}
		// It draws, but without the shader: the card refuses it, or the window
		// has another size. The player will see for itself.
		if drawn.IsZero() && len(raw) > 100 {
			drawn = time.Now()
		}
		if !drawn.IsZero() && time.Since(drawn) > 2*time.Second {
			return
		}
		time.Sleep(50 * time.Millisecond)
	}
}

// nscaleCompileArgs: the frame has the film's size, pixel format and curve,
// all of which end up in the shaders' text. No sound, no scripts, and the
// display is left as it is.
func nscaleCompileArgs(p nscale.Plan, path string, pic nscalePicture, pipe string, wid uintptr) []string {
	matrix := pic.Matrix
	if matrix == "dolbyvision" {
		matrix = "bt.2020-ncl"
	}
	args := append([]string{"--vo=gpu-next"}, gpuAPIArgs()...)
	args = append(args,
		"--target-colorspace-hint=no", "--hwdec=no", "--no-audio", "--ao=null", "--osc=no", "--osd-level=0", "--load-scripts=no",
		"--input-default-bindings=no", "--idle=no", "--pause", "--keep-open=yes", "--keepaspect=no", "--msg-level=all=no",
		"--input-ipc-server="+pipe,
		"--glsl-shaders-append="+path,
		fmt.Sprintf("--vf=format=fmt=%s:colorlevels=limited:colormatrix=%s:gamma=%s:primaries=%s", pic.format(), matrix, pic.Gamma, pic.Prim))
	args = append(args, windowArgs(wid)...)
	args = append(args, NoMediaControls()...)
	return append(args, "--", fmt.Sprintf("av://lavfi:color=size=%dx%d:rate=1", p.Film.W, p.Film.H))
}
