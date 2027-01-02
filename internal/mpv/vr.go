package mpv

import (
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"path/filepath"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/shaders"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// VR panoramic projection for watching 180° / 360° / fisheye / EAC videos on
// a flat monitor via vr-projection.glsl (MAINPRESUB).

const (
	VrDefaultFovDeg        = 100.0
	VrMinFovDeg            = 20.0
	VrMaxFovDeg            = 165.0
	VrDefaultFisheyeFovDeg = 180.0
	VrMinRollDeg           = -45.0
	VrMaxRollDeg           = 45.0
)

// VrMode is the VR projection setup carried in LiveSnapshot.
// Camera angles live separately in VrCamera so high-frequency drags never
// flood the state stream or re-render the player chrome.
type VrMode struct {
	Enabled    bool    `json:"enabled"`
	Geometry   string  `json:"geometry"`           // "flat", "180", "360", "fisheye", "cylindrical", "eac"
	Stereo     string  `json:"stereo"`             // "mono", "sbs", "tb"
	Eye        string  `json:"eye"`                // "left", "right", "both"
	Fov        float64 `json:"fov"`                // horizontal viewing FOV in degrees (20..165)
	Roll       float64 `json:"roll,omitempty"`     // horizon tilt in degrees (-45..45)
	FisheyeFov float64 `json:"fisheyeFov"`         // fisheye lens FOV in degrees (90..360)
	Sampling   string  `json:"sampling"`           // "linear", "mitchell", "lanczos"
	Detected   bool    `json:"detected,omitempty"` // true when the file was recognised as VR
	Source     string  `json:"source,omitempty"`   // "memory", "filename", "shape", "user", ""
	Last       VrShape `json:"last"`               // what the film was last shown as, also while flat
}

// VrShape is how a film's picture is packed, and the eye shown of it.
type VrShape struct {
	Geometry string `json:"geometry"` // "" unknown
	Stereo   string `json:"stereo"`
	Eye      string `json:"eye"`
}

// Shape is the mode's own, or while flat the one it had.
func (m VrMode) Shape() VrShape {
	if m.Enabled {
		return VrShape{m.Geometry, m.Stereo, m.Eye}
	}
	return m.Last
}

// VrCamera is the live camera orientation pushed from the player page.
type VrCamera struct {
	Epoch uint64  `json:"epoch"`
	Yaw   float64 `json:"yaw"`   // radians
	Pitch float64 `json:"pitch"` // radians
	Roll  float64 `json:"roll"`  // radians
	Fov   float64 `json:"fov"`   // degrees (<=0 keeps current)
}

// DefaultVrMode is flat 2D playback with sensible defaults ready when VR turns on.
func DefaultVrMode(defaultFov float64) VrMode {
	if defaultFov < VrMinFovDeg || defaultFov > VrMaxFovDeg {
		defaultFov = VrDefaultFovDeg
	}
	return VrMode{
		Enabled:    false,
		Geometry:   "flat",
		Stereo:     "sbs",
		Eye:        "left",
		Fov:        defaultFov,
		FisheyeFov: VrDefaultFisheyeFovDeg,
		Sampling:   "linear",
	}
}

// Normalized clamps fields and resolves unsupported geometry+stereo pairs.
func (m VrMode) Normalized(defaultFov float64) VrMode {
	if defaultFov < VrMinFovDeg || defaultFov > VrMaxFovDeg {
		defaultFov = VrDefaultFovDeg
	}
	if math.IsNaN(m.Fov) || m.Fov <= 0 {
		m.Fov = defaultFov
	} else {
		m.Fov = math.Max(VrMinFovDeg, math.Min(VrMaxFovDeg, m.Fov))
	}
	if math.IsNaN(m.FisheyeFov) || m.FisheyeFov <= 0 {
		m.FisheyeFov = VrDefaultFisheyeFovDeg
	} else {
		m.FisheyeFov = math.Max(90, math.Min(360, m.FisheyeFov))
	}
	if math.IsNaN(m.Roll) || math.IsInf(m.Roll, 0) {
		m.Roll = 0
	} else {
		m.Roll = math.Max(VrMinRollDeg, math.Min(VrMaxRollDeg, m.Roll))
	}
	switch m.Geometry {
	case "180", "360", "fisheye", "cylindrical", "eac":
	default:
		m.Geometry = "flat"
	}
	if !m.Enabled || m.Geometry == "flat" {
		m.Enabled = false
		m.Geometry = "flat"
	}
	switch m.Stereo {
	case "mono", "sbs", "tb":
	default:
		if m.Geometry == "180" || m.Geometry == "fisheye" {
			m.Stereo = "sbs"
		} else {
			m.Stereo = "mono"
		}
	}
	if m.Enabled {
		_, fixedStereo, ok := vrProjectionIndex(m.Geometry, m.Stereo)
		if !ok {
			m.Enabled = false
			m.Geometry = "flat"
		} else {
			m.Stereo = fixedStereo
		}
	}
	switch m.Eye {
	case "left", "right", "both":
	default:
		m.Eye = "left"
	}
	if m.Stereo == "mono" {
		m.Eye = "left"
	}
	switch m.Sampling {
	case "linear", "mitchell", "lanczos":
	default:
		m.Sampling = "linear"
	}
	return m
}

// vrProjectionIndex maps (geometry, stereo) to vr-projection.glsl's vrProj index.
// Unsupported pairings fall back to a supported stereo packing for that geometry.
func vrProjectionIndex(geometry, stereo string) (idx int, resolvedStereo string, ok bool) {
	switch geometry {
	case "360":
		switch stereo {
		case "sbs":
			return 8, "sbs", true
		case "tb":
			return 4, "tb", true
		default:
			return 0, "mono", true
		}
	case "180":
		if stereo == "mono" {
			return 3, "mono", true
		}
		return 2, "sbs", true
	case "fisheye":
		if stereo == "mono" {
			return 9, "mono", true
		}
		return 1, "sbs", true
	case "cylindrical":
		return 5, "mono", true
	case "eac":
		if stereo == "sbs" || stereo == "tb" {
			return 7, "sbs", true
		}
		return 6, "mono", true
	default:
		return 0, stereo, false
	}
}

func vrEyeIndex(eye string) int {
	switch eye {
	case "right":
		return 1
	case "both":
		return 2
	default:
		return 0
	}
}

func vrSampleIndex(s string) int {
	switch s {
	case "mitchell":
		return 1
	case "lanczos":
		return 2
	default:
		return 0
	}
}

func normalizeAngle(a float64) float64 {
	if math.IsNaN(a) || math.IsInf(a, 0) {
		return 0
	}
	return math.Remainder(a, 2*math.Pi)
}

// vrYawLimitRad returns the symmetric horizontal yaw bound (in radians) for
// front-hemisphere formats when 180° clamping is active, or 0 for full 360° wrap.
func vrYawLimitRad(m VrMode, limit180 bool) float64 {
	if !limit180 {
		return 0
	}
	switch m.Geometry {
	case "180":
		return math.Pi / 2
	case "fisheye":
		fov := m.FisheyeFov
		if fov <= 0 {
			fov = VrDefaultFisheyeFovDeg
		}
		if fov < 350 {
			return math.Min(math.Pi, fov*math.Pi/360.0)
		}
	}
	return 0
}

func clampVrCamera(cam VrCamera, m VrMode, fallbackFov float64, limit180 bool) VrCamera {
	const eps = 1e-5
	cam.Yaw = normalizeAngle(cam.Yaw)
	if maxYaw := vrYawLimitRad(m, limit180); maxYaw > 0 {
		cam.Yaw = math.Max(-maxYaw, math.Min(maxYaw, cam.Yaw))
	}
	if math.IsNaN(cam.Pitch) || math.IsInf(cam.Pitch, 0) {
		cam.Pitch = 0
	}
	cam.Pitch = math.Max(-math.Pi/2+eps, math.Min(math.Pi/2-eps, cam.Pitch))
	cam.Roll = math.Max(VrMinRollDeg*math.Pi/180, math.Min(VrMaxRollDeg*math.Pi/180, normalizeAngle(cam.Roll)))
	if math.IsNaN(cam.Fov) || cam.Fov <= 0 {
		cam.Fov = fallbackFov
	}
	cam.Fov = math.Max(VrMinFovDeg, math.Min(VrMaxFovDeg, cam.Fov))
	return cam
}

func vrCamDeltaOpt(m VrMode, cam VrCamera) string {
	fovDeg := m.Fov
	if cam.Fov > 0 {
		fovDeg = cam.Fov
	}
	return fmt.Sprintf(
		"vrFov=%.5f,vrYaw=%.5f,vrPitch=%.5f,vrRoll=%.5f",
		fovDeg*math.Pi/180.0, cam.Yaw, cam.Pitch, cam.Roll,
	)
}

func vrShaderOpts(m VrMode, cam VrCamera) map[string]string {
	proj, _, _ := vrProjectionIndex(m.Geometry, m.Stereo)
	fovDeg := m.Fov
	if cam.Fov > 0 {
		fovDeg = cam.Fov
	}
	return map[string]string{
		"vrFov":     fmt.Sprintf("%.5f", fovDeg*math.Pi/180.0),
		"vrYaw":     fmt.Sprintf("%.5f", cam.Yaw),
		"vrPitch":   fmt.Sprintf("%.5f", cam.Pitch),
		"vrRoll":    fmt.Sprintf("%.5f", cam.Roll),
		"vrProj":    fmt.Sprintf("%d", proj),
		"vrEye":     fmt.Sprintf("%d", vrEyeIndex(m.Eye)),
		"vrFishFov": fmt.Sprintf("%.5f", m.FisheyeFov*math.Pi/180.0),
		"vrSample":  fmt.Sprintf("%d", vrSampleIndex(m.Sampling)),
	}
}

/* ---------- The extension ---------- */

// VrDir is where the VR 全景播放 extension keeps its shader.
func VrDir(dataDir string) string { return filepath.Join(dataDir, "extensions", "vr-player") }

// VrExtState says what dir holds, as HDRAnalysisState does.
func VrExtState(dir string) string {
	return stampedState(dir, shaders.VrFile, shaders.VrStamp, shaders.VrABI)
}

// vrShader is the projection's shader mpv may load, "" when the extension is
// missing or doesn't fit this build.
func (c *Controller) vrShader() string {
	dir := VrDir(c.dataDir())
	if VrExtState(dir) != "ok" {
		return ""
	}
	return filepath.Join(dir, shaders.VrFile)
}

/* ---------- Controller state & methods ---------- */

// vrState holds all per-controller VR projection state; mu serializes VR mode,
// reset and camera IPC (always acquired before Controller.mu).
type vrState struct {
	mu         sync.Mutex
	mode       VrMode
	cam        VrCamera
	camDirty   bool
	camRunning bool
	camFailed  bool
	epoch      uint64
	detected   bool

	// The settings, kept here: the store may be busy saving, and a mouse
	// move must not wait for it.
	fov     float64 // 0: VrDefaultFovDeg
	turnAll bool    // 180° films turn all the way round

	// The size of a film says something only once it is this film's: while
	// the next one loads, what arrives is still the last one's. loading:
	// loadfile hasn't answered; entry: the playlist entry it answered with
	// (0 for mpv's first file); started: the entry of the last start-file.
	loading        bool
	entry, started int64
	w, h           int // since the last start-file, 0 none yet
}

// VrEnabled reports whether VR projection is currently active.
func (c *Controller) VrEnabled() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.vr.mode.Enabled
}

// VrState returns the current VR projection mode.
func (c *Controller) VrState() VrMode {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.vr.mode
}

// VrCamera returns the current live VR camera orientation.
func (c *Controller) VrCamera() VrCamera {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.vr.cam
}

func (c *Controller) vrDefaultFovLocked() float64 {
	if f := c.vr.fov; f >= VrMinFovDeg && f <= VrMaxFovDeg {
		return f
	}
	return VrDefaultFovDeg
}

func (c *Controller) vrLimit180Locked() bool { return !c.vr.turnAll }

func (c *Controller) setVrPrefsLocked(fov float64, limit180 bool) {
	c.vr.fov, c.vr.turnAll = fov, !limit180
}

// SetVrPrefs follows the settings.
func (c *Controller) SetVrPrefs(fov float64, limit180 bool) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.setVrPrefsLocked(fov, limit180)
}

// VrFile is the file the VR state belongs to: the one being loaded, too.
func (c *Controller) VrFile() PlayRequest {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.source
}

func (c *Controller) vrStopLocked() {
	c.vr.epoch++
	c.vr.camDirty = false
}

func (c *Controller) vrFillSnapshotLocked(s *LiveSnapshot) {
	s.Vr = c.vr.mode
	s.VrEpoch = c.vr.epoch
	if s.Vr.Geometry == "" {
		s.Vr = DefaultVrMode(VrDefaultFovDeg)
	}
}

// vrBeginLoad holds vr.mu across a file switch so no SetVrMode, ResetVrCamera,
// or camera write can slip between updating c.source and resetting VR state.
// Callers must invoke the returned finish function after releasing c.mu.
func (c *Controller) vrBeginLoad() func(wasVr bool, aspect string) {
	c.vr.mu.Lock()
	return func(wasVr bool, aspect string) {
		defer c.vr.mu.Unlock()
		if wasVr {
			if err := errors.Join(c.syncShaders(), c.SetAspect(aspect)); err != nil {
				c.Notify(i18n.T("mpv.err.vr", err))
			}
		}
	}
}

// resetVrForNewFileLocked clears per-file VR state when a new file starts.
// Returns true if mpv had VR active and needs shader/aspect cleanup.
func (c *Controller) resetVrForNewFileLocked() bool {
	wasOn := c.vr.mode.Enabled
	fov := c.vrDefaultFovLocked()
	c.vr.mode = DefaultVrMode(fov)
	c.recenterVrLocked(fov)
	c.vr.detected = false
	c.dirty = true
	return wasOn
}

// Invalidate delayed camera updates from either player surface, even if
// the previous and new cameras have exactly the same FOV and roll.
func (c *Controller) recenterVrLocked(fov float64) {
	c.vr.epoch++
	c.vr.cam = VrCamera{Fov: fov, Epoch: c.vr.epoch}
	c.vr.camDirty, c.vr.camFailed = false, false
}

// SetVrMode switches VR projection on/off or updates projection, stereo, eye,
// FOV, fisheye lens FOV or sampling filter.
func (c *Controller) SetVrMode(mode VrMode) error {
	return c.setVrMode(mode, nil)
}

// A detection result may arrive after a file change or a manual selection.
func (c *Controller) setVrMode(mode VrMode, detectedAt *uint64) error {
	c.vr.mu.Lock()
	defer c.vr.mu.Unlock()
	c.mu.Lock()
	if detectedAt != nil && *detectedAt != c.vr.epoch {
		c.mu.Unlock()
		return nil
	}
	c.vr.detected = true
	defaultFov := c.vrDefaultFovLocked()
	wasOn := c.vr.mode.Enabled
	prevGeom, prevStereo := c.vr.mode.Geometry, c.vr.mode.Stereo
	norm := mode.Normalized(defaultFov)
	// Once VR, a film stays one for its button and keys, also while it
	// shows flat.
	norm.Detected = norm.Detected || norm.Enabled || c.vr.mode.Detected
	// Switched off it keeps its shape, for when it is switched on again.
	if was := c.vr.mode.Shape(); !norm.Enabled && was.Geometry != "" {
		norm.Last = was
	} else {
		norm.Last = norm.Shape()
	}
	// Keep the user's current viewing angles when adjusting FOV/roll/eye/sampling;
	// recenter when entering VR or changing the underlying projection layout.
	if !wasOn || !norm.Enabled || norm.Geometry != prevGeom || norm.Stereo != prevStereo {
		norm.Roll = 0
		c.recenterVrLocked(norm.Fov)
	} else {
		c.vr.cam.Fov = norm.Fov
		c.vr.cam.Roll = norm.Roll * math.Pi / 180.0
		c.vr.cam = clampVrCamera(c.vr.cam, norm, norm.Fov, c.vrLimit180Locked())
		norm.Roll = math.Round(c.vr.cam.Roll*180.0/math.Pi*10) / 10
	}
	c.vr.mode = norm
	c.vr.camDirty = false
	cam := c.vr.cam
	aspect := c.aspectMode
	connected := c.cmdc != nil
	c.dirty = true
	c.mu.Unlock()

	if !connected {
		return nil
	}
	var err error
	if norm.Enabled {
		if c.vrShader() == "" {
			err = errors.New(shaders.VrFile + " unavailable")
		} else if !wasOn && !c.vrDraws() {
			err = errors.New(i18n.T("mpv.err.vrRenderer"))
		} else {
			timeout := 2 * time.Second
			if !wasOn {
				timeout = 8 * time.Second
			}
			if err = c.setShaderOptsTimeout(vrShaderOpts(norm, cam), timeout); err == nil {
				err = c.syncShaders()
			}
		}
		if err == nil && !wasOn {
			err = c.applyAspect("no", "no", "no", 0)
		}
		if err != nil {
			// A partial activation must not leave a stretched 2D picture.
			c.mu.Lock()
			c.vr.mode = DefaultVrMode(defaultFov)
			c.vr.mode.Detected, c.vr.mode.Last = norm.Detected, norm.Last
			c.recenterVrLocked(defaultFov)
			c.dirty = true
			c.mu.Unlock()
			err = errors.Join(err, c.syncShaders(), c.SetAspect(aspect))
		}
	} else if wasOn {
		err = errors.Join(c.syncShaders(), c.SetAspect(aspect))
	}
	if err != nil {
		c.Notify(i18n.T("mpv.err.vr", err))
	}
	return err
}

// vrDraws says whether mpv's renderer can turn the picture. Without a usable
// graphics driver mpv on Linux falls back to older ones (platform_linux.go)
// that leave the projection out: the film would be stretched, no more.
func (c *Controller) vrDraws() bool {
	raw, err := c.conn().call(2*time.Second, "get_property", "current-vo")
	return err != nil || vrRenderer(raw)
}

func vrRenderer(currentVO json.RawMessage) bool {
	var vo string
	_ = json.Unmarshal(currentVO, &vo)
	switch vo {
	case "gpu", "x11", "wlshm":
		return false
	}
	return true
}

// SetVrCamera records the latest yaw/pitch/roll/fov and wakes the coalescing
// pump so stale intermediate mouse moves never queue up behind an in-flight
// mpv IPC call.
func (c *Controller) SetVrCamera(cam VrCamera) error {
	c.mu.Lock()
	if !c.vr.mode.Enabled || c.cmdc == nil || cam.Epoch != c.vr.epoch {
		c.mu.Unlock()
		return nil
	}
	limit180 := c.vrLimit180Locked()
	fovChanged := cam.Fov > 0 && math.Abs(cam.Fov-c.vr.mode.Fov) >= 0.05
	cam = clampVrCamera(cam, c.vr.mode, c.vr.mode.Fov, limit180)
	rollDeg := math.Round(cam.Roll*180.0/math.Pi*10) / 10
	rollChanged := math.Abs(rollDeg-c.vr.mode.Roll) >= 0.05
	c.vr.cam = cam
	if fovChanged {
		c.vr.mode.Fov = cam.Fov
		c.dirty = true
	}
	if rollChanged {
		c.vr.mode.Roll = rollDeg
		c.dirty = true
	}
	if c.shOpts == nil {
		c.shOpts = map[string]string{}
	}
	fovDeg := c.vr.mode.Fov
	if cam.Fov > 0 {
		fovDeg = cam.Fov
	}
	c.shOpts["vrFov"] = fmt.Sprintf("%.5f", fovDeg*math.Pi/180.0)
	c.shOpts["vrYaw"] = fmt.Sprintf("%.5f", cam.Yaw)
	c.shOpts["vrPitch"] = fmt.Sprintf("%.5f", cam.Pitch)
	c.shOpts["vrRoll"] = fmt.Sprintf("%.5f", cam.Roll)
	c.vr.camDirty = true
	if !c.vr.camRunning {
		c.vr.camRunning = true
		go c.sendVrCamera()
	}
	c.mu.Unlock()
	return nil
}

// Drain only the latest camera. Input never waits for IPC. Taking vr.mu
// before reading the delta orders each write against resets and file changes.
func (c *Controller) sendVrCamera() {
	for {
		c.vr.mu.Lock()
		c.mu.Lock()
		cc := c.cmdc
		if !c.vr.camDirty || !c.vr.mode.Enabled || cc == nil {
			c.vr.camDirty, c.vr.camRunning = false, false
			c.mu.Unlock()
			c.vr.mu.Unlock()
			return
		}
		c.vr.camDirty = false
		delta := vrCamDeltaOpt(c.vr.mode, c.vr.cam)
		c.mu.Unlock()
		_, err := cc.call(400*time.Millisecond, "change-list", "glsl-shader-opts", "add", delta)
		if err != nil {
			// Older mpv builds may only accept the full list.
			err = c.setShaderOpts(nil)
		}
		c.mu.Lock()
		notify := err != nil && !c.vr.camFailed && c.cmdc == cc
		c.vr.camFailed = err != nil
		c.mu.Unlock()
		if notify {
			c.Notify(i18n.T("mpv.err.vr", err))
		}
		c.vr.mu.Unlock()
	}
}

// ResetVrCamera recenters yaw/pitch/roll and resets FOV to the configured default.
func (c *Controller) ResetVrCamera() error {
	c.vr.mu.Lock()
	defer c.vr.mu.Unlock()
	c.mu.Lock()
	if !c.vr.mode.Enabled || c.cmdc == nil {
		c.mu.Unlock()
		return nil
	}
	fov := c.vrDefaultFovLocked()
	c.vr.mode.Fov = fov
	c.vr.mode.Roll = 0
	c.recenterVrLocked(fov)
	m, cam := c.vr.mode, c.vr.cam
	c.dirty = true
	c.mu.Unlock()
	err := c.setShaderOpts(vrShaderOpts(m, cam))
	if err != nil {
		c.Notify(i18n.T("mpv.err.vr", err))
	}
	return err
}

// vrLaunchedLocked is for a new mpv. Its first start-file may come before
// anyone listens: the last film's size must not stand for this one's.
func (c *Controller) vrLaunchedLocked() {
	c.resetVrForNewFileLocked()
	c.vr.loading, c.vr.entry = false, 0
	c.vrFileStartedLocked(0)
}

// vrFileStartedLocked: from here on, sizes are those of the playlist entry id.
func (c *Controller) vrFileStartedLocked(id int64) {
	c.vr.started, c.vr.w, c.vr.h = id, 0, 0
}

// vrFileLoaded takes loadfile's answer. The file may have started already.
func (c *Controller) vrFileLoaded(answer json.RawMessage) {
	var a struct {
		ID int64 `json:"playlist_entry_id"`
	}
	_ = json.Unmarshal(answer, &a)
	c.mu.Lock()
	c.vr.loading, c.vr.entry = false, a.ID
	epoch := c.vr.epoch
	c.mu.Unlock()
	go c.detectVr(epoch)
}

// vrSizedLocked notes the playing file's size and looks at it, once.
func (c *Controller) vrSizedLocked(w, h int) {
	if w <= 0 || h <= 0 || c.vr.w > 0 {
		return
	}
	c.vr.w, c.vr.h = w, h
	go c.detectVr(c.vr.epoch)
}

// detectVr asks OnVrDetect about the file, once its size is known. epoch is
// the caller's: a file, a choice or a reset since then has settled it.
func (c *Controller) detectVr(epoch uint64) error {
	c.mu.Lock()
	req, cb, w, h := c.source, c.OnVrDetect, c.vr.w, c.vr.h
	if epoch != c.vr.epoch || c.vr.detected || cb == nil || w <= 0 || c.vr.loading || c.vr.started < c.vr.entry ||
		req.Path == "" || req.BlurayMenu || c.snap.DiscMenuActive || vfs.IsAudioFile(req.Path) || vfs.IsImageFile(req.Path) {
		c.mu.Unlock()
		return nil
	}
	c.vr.detected = true
	c.mu.Unlock()
	mode, on := cb(req, w, h)
	if mode != nil && on {
		return c.setVrMode(*mode, &epoch)
	}
	if !on {
		c.mu.Lock()
		if epoch == c.vr.epoch {
			c.vr.detected = false
		}
		c.mu.Unlock()
	}
	return nil
}

// DetectVr looks at the open film unless that was done, or the user chose.
func (c *Controller) DetectVr() error {
	c.mu.Lock()
	epoch := c.vr.epoch
	c.mu.Unlock()
	return c.detectVr(epoch)
}

// ForgetVr makes the open film a plain one nothing is known of.
func (c *Controller) ForgetVr() error {
	c.mu.Lock()
	known := c.vr.mode.Enabled || c.vr.mode.Detected || c.vr.detected
	mode := DefaultVrMode(c.vrDefaultFovLocked())
	c.mu.Unlock()
	if !known {
		return nil
	}
	err := c.setVrMode(mode, nil)
	c.mu.Lock()
	c.vr.detected, c.vr.mode.Detected, c.vr.mode.Last = false, false, VrShape{}
	c.dirty = true
	c.mu.Unlock()
	return err
}
