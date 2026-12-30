package service

import (
	"context"
	"encoding/base64"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// The scrub previews: a media server's ready-made pictures where it has
// them (vfs/previews.go), frames a hidden mpv makes otherwise.

// serverShots are the media server's pictures of the playing file. ready
// closes once the server has said whether it has any.
type serverShots struct {
	key   string
	ready chan struct{}
	set   vfs.ServerPreviews
	// ctx ends when another file plays or the player closes.
	ctx    context.Context
	cancel context.CancelFunc
}

// previewLookup is how long a server may take to say what it has. A BIF file
// comes whole with the answer.
const previewLookup = 45 * time.Second

func isRemotePath(p string) bool {
	return strings.HasPrefix(p, "http://") || strings.HasPrefix(p, "https://") || strings.HasPrefix(p, `\\`)
}

// shotsNow is what the server has of the playing file, asked for on the
// first call; nil when it isn't a media server's.
func (a *AppAPI) shotsNow() *serverShots {
	req := a.mpv.CurrentRequest()
	srv, ok := a.serverByID(req.ServerID)
	ps := a.playerShell()
	ps.mu.Lock()
	defer ps.mu.Unlock()
	if !ok || !vfs.IsMediaServer(srv.Protocol) || !isRemotePath(req.Path) || req.Live {
		ps.dropShots()
		return nil
	}
	key := srv.ID + "\x00" + req.ReportItemID + "\x00" + req.Path
	if ps.shots != nil && ps.shots.key == key {
		return ps.shots
	}
	ps.dropShots()
	s := &serverShots{key: key, ready: make(chan struct{})}
	s.ctx, s.cancel = context.WithCancel(context.Background())
	ps.shots = s
	go func() {
		defer close(s.ready)
		ctx, cancel := context.WithTimeout(s.ctx, previewLookup)
		defer cancel()
		if set, err := vfs.OpenServerPreviews(ctx, srv, req.ReportItemID, req.Path); err == nil {
			s.set = set
		}
	}()
	return s
}

// dropShots forgets the server's pictures. ps.mu held.
func (ps *playerShell) dropShots() {
	if ps.shots != nil {
		ps.shots.cancel()
		ps.shots = nil
	}
}

// wait is the pictures, or nil when there are none or the answer takes
// longer than d.
func (s *serverShots) wait(d time.Duration) vfs.ServerPreviews {
	if s == nil {
		return nil
	}
	select {
	case <-s.ready:
		return s.set
	default:
	}
	if d <= 0 {
		return nil
	}
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-s.ready:
		return s.set
	case <-t.C:
		return nil
	}
}

// previewModes: whether the playing file may have previews at all, and
// whether frames of it may be made here.
func (a *AppAPI) previewModes() (any, here bool) {
	mode := a.store.Snapshot().Settings.ScrubPreview
	path := a.mpv.CurrentRequest().Path
	if mode == "off" || path == "" || vfs.IsAudioFile(path) || vfs.IsImageFile(path) {
		return false, false
	}
	return true, mode == "on" || !isRemotePath(path)
}

// warmPreviews prepares the previews of a file that began to play.
func (a *AppAPI) warmPreviews(at float64) {
	on, here := a.previewModes()
	if !on {
		return
	}
	path := a.mpv.CurrentRequest().Path
	shots := a.shotsNow()
	if set := shots.wait(previewLookup); set != nil {
		set.Warm(shots.ctx, at)
		return
	}
	if here && a.mpv.CurrentRequest().Path == path {
		a.mpv.WarmThumbnails()
	}
}

func jpegURL(img []byte) string {
	if len(img) == 0 {
		return ""
	}
	return "data:image/jpeg;base64," + base64.StdEncoding.EncodeToString(img)
}

// PlayerThumbnail returns the scrub preview at sec as a data URL, or "" when
// this file has none (Settings.ScrubPreview: "auto" makes frames of local
// files only, so network sources cost no extra traffic).
func (a *AppAPI) PlayerThumbnail(sec float64) (string, error) {
	on, here := a.previewModes()
	if !on {
		return "", nil
	}
	if set := a.shotsNow().wait(5 * time.Second); set != nil {
		ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
		defer cancel()
		if img, err := set.At(ctx, sec); err == nil {
			return jpegURL(img), nil
		}
	}
	if !here {
		return "", nil
	}
	img, err := a.mpv.Thumbnail(sec)
	if err != nil {
		return "", nil
	}
	return jpegURL(img), nil
}

// PlayerThumbnailNear returns a preview close to sec that is already here
// (instant, nothing fetched or decoded from the film), or "".
func (a *AppAPI) PlayerThumbnailNear(sec float64) string {
	on, here := a.previewModes()
	if !on {
		return ""
	}
	if set := a.shotsNow().wait(0); set != nil {
		return jpegURL(set.Near(sec))
	}
	if !here {
		return ""
	}
	return jpegURL(a.mpv.ThumbnailNear(sec))
}

// PlayerPreviewEnabled reports whether the playing file gets scrub previews.
func (a *AppAPI) PlayerPreviewEnabled() bool {
	on, here := a.previewModes()
	return on && (here || a.shotsNow().wait(previewLookup) != nil)
}
