package service

import (
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// scansRunning counts the scans of the whole library under way.
var scansRunning atomic.Int32

// rescanTries is when each server was last asked by RescanDueSources: one
// that doesn't answer isn't asked at every look.
var rescanTries = struct {
	sync.Mutex
	at map[string]time.Time
}{at: map[string]time.Time{}}

// rescanning: RescanDueSources is at work. A big library takes longer to read
// than the shortest time that can be set.
var rescanning atomic.Bool

const rescanRetry = 30 * time.Minute

// timed says whether srv's folders are read again after a time, not only at
// a launch or by hand. A cloud drive has one of its own.
func timed(srv store.MountServer) bool {
	return strings.HasSuffix(srv.Rescan, "m") || strings.HasSuffix(srv.Rescan, "h") || strings.HasSuffix(srv.Rescan, "d") ||
		srv.Rescan == "" && vfs.IsDrive(srv)
}

// RescanDueSources reads the servers again whose time has come (检查新影片)
// while the app stays open. It returns the library as it is then, nil when no
// server was read. What is playing keeps its server to itself.
func (a *AppAPI) RescanDueSources() []vfs.MediaItem {
	if scansRunning.Load() > 0 || !rescanning.CompareAndSwap(false, true) {
		return nil // a scan is under way
	}
	defer rescanning.Store(false)
	st, dir := a.accountState()
	known, now := scanNotes(dir), time.Now()
	playing := ""
	if a.mpv != nil && a.mpv.IsRunning() {
		playing = a.mpv.CurrentRequest().ServerID
	}
	read := false
	for _, srv := range st.Servers {
		if !timed(srv) || srv.ID == playing || srv.NeedsLogin || len(vfs.LibraryRoots(srv)) == 0 || !rescanDue(srv, known[srv.ID], now) || !rescanTry(srv, now) {
			continue
		}
		items, whole := a.listSingleServer(srv, a.cachedLibrary(dir))
		if !whole {
			continue
		}
		a.tagScan(items)
		a.keepScan(dir, srv, items)
		read = true
	}
	if !read || a.store.AccountDir() != dir {
		return nil
	}
	return a.cachedLibrary(dir)
}

func rescanTry(srv store.MountServer, now time.Time) bool {
	rescanTries.Lock()
	defer rescanTries.Unlock()
	if last, ok := rescanTries.at[srv.ID]; ok && now.Sub(last) < min(rescanRetry, rescanAge(srv)) {
		return false
	}
	rescanTries.at[srv.ID] = now
	return true
}
