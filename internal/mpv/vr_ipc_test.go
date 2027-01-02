package mpv

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/shaders"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/sysproc"
)

// Opt-in like TestEnhanceIPC. Exercise the actual gpu-next pass, not just
// whether mpv accepted a shader filename.
func TestVrProjectionIPC(t *testing.T) {
	exe := os.Getenv("MPG_MPV_EXE")
	if os.Getenv("MPG_MPV_IT") != "1" || exe == "" {
		t.Skip("set MPG_MPV_IT=1 and MPG_MPV_EXE to test mpv")
	}
	root := t.TempDir()
	paths, err := shaders.EnsureRuntimeAssets(root)
	if err != nil {
		t.Fatal(err)
	}
	pipe, cleanup := ipcAddress("vr-test", 0)
	defer cleanup()
	logFile := filepath.Join(root, "mpv.log")
	cmd := exec.Command(exe, "--no-config", "--gpu-shader-cache=no", "--load-scripts=no", "--no-audio", "--vo=gpu-next", "--geometry=480x270", "--focus-on=never", "--log-file="+logFile, "--input-ipc-server="+pipe, "av://lavfi:testsrc2=size=640x320:rate=24")
	sysproc.Background(cmd, true, 0)
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		if t.Failed() {
			b, _ := os.ReadFile(logFile)
			for _, line := range strings.Split(string(b), "\n") {
				if strings.Contains(line, "[e]") || strings.Contains(line, "[f]") || strings.Contains(line, "[w]") {
					t.Log(line)
				}
			}
		}
	}()
	conn, err := dialIPC(pipe, 6*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	cc := newCmdConn(conn)
	defer cc.close()
	c := &Controller{cmdc: cc, shaderPaths: paths, portableRoot: root}
	putVrExt(t, root, shaders.VrABI)
	waitFor := func(prop, part string) {
		t.Helper()
		var last string
		for end := time.Now().Add(6 * time.Second); time.Now().Before(end); {
			raw, err := cc.call(time.Second, "get_property", prop)
			last = string(raw)
			if err == nil && strings.Contains(last, part) {
				return
			}
			time.Sleep(50 * time.Millisecond)
		}
		t.Fatalf("%s missing %q: %.400s", prop, part, last)
	}
	waitFor("video-params", "640")
	if err := c.SetVrMode(VrMode{Enabled: true, Geometry: "360", Stereo: "mono"}); err != nil {
		t.Fatal(err)
	}
	waitFor("vo-passes", "MyPlayerGO VR")
	cam := c.VrCamera()
	cam.Yaw = 0.75
	if err := c.SetVrCamera(cam); err != nil {
		t.Fatal(err)
	}
	waitFor("glsl-shader-opts", `"vrYaw":"0.75000"`)
	if err := c.ResetVrCamera(); err != nil {
		t.Fatal(err)
	}
	waitFor("glsl-shader-opts", `"vrYaw":"0.00000"`)
	if err := c.SetVrMode(DefaultVrMode(100)); err != nil {
		t.Fatal(err)
	}
	waitFor("keepaspect", "true")
}
