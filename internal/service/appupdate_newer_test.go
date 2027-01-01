//go:build !linux && !ios

package service

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/buildinfo"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// feedOf is a release feed whose newest version can be changed, "" for one
// that doesn't answer; broken makes its downloads fail.
type feedOf struct {
	version string
	broken  bool
}

func newerUpdater(t *testing.T, f *feedOf) (*updater, chan string) {
	t.Helper()
	mux := http.NewServeMux()
	srv := httptest.NewServer(mux)
	t.Cleanup(srv.Close)
	mux.HandleFunc("/latest", func(w http.ResponseWriter, _ *http.Request) {
		if f.version == "" {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		name := "MyPlayerGO-" + f.version + "-windows-x64-setup.exe"
		if runtime.GOOS == "darwin" {
			name = "MyPlayerGO-" + f.version + "-macos-" + runtime.GOARCH + ".dmg"
		}
		sum := sha256.Sum256([]byte(f.version))
		fmt.Fprintf(w, `{"tag_name":"v%s","body":"notes %s","assets":[{"name":"%s","browser_download_url":"%s/pkg/%s","size":%d,"digest":"sha256:%s"}]}`, f.version, f.version, name, srv.URL, f.version, len(f.version), hex.EncodeToString(sum[:]))
	})
	mux.HandleFunc("/pkg/", func(w http.ResponseWriter, r *http.Request) {
		if f.broken {
			w.WriteHeader(http.StatusNotFound)
			return
		}
		_, _ = w.Write([]byte(filepath.Base(r.URL.Path)))
	})
	t.Setenv("MPG_UPDATE_FEED", srv.URL+"/latest")
	oldVer, oldStart, oldQuit := buildinfo.Version, startApply, quitForUpdate
	buildinfo.Version = "8.0.0"
	applied := make(chan string, 4)
	pending := 0
	startApply = func(_, _, version string, _ bool, _ string) error { pending++; applied <- version; return nil }
	quits := make(chan struct{}, 4)
	quitForUpdate = func(*AppAPI) { quits <- struct{}{} }
	t.Cleanup(func() {
		for ; pending > 0; pending-- { // apply quits a moment later
			<-quits
		}
		buildinfo.Version, startApply, quitForUpdate = oldVer, oldStart, oldQuit
		noApplyOnQuit.Store(false)
	})
	u := &updater{api: newTestAPI(t), hc: srv.Client(), dir: t.TempDir(), canInstall: true}
	u.st = UpdateState{Phase: "idle", Current: buildinfo.Version}
	return u, applied
}

func (u *updater) waitFor(t *testing.T, phase, version string) {
	t.Helper()
	for end := time.Now().Add(10 * time.Second); time.Now().Before(end); time.Sleep(10 * time.Millisecond) {
		if st := u.snapshot(); st.Phase == phase && st.Version == version {
			return
		}
	}
	t.Fatalf("want %s %s, have %+v", phase, version, u.snapshot())
}

func wantApplied(t *testing.T, got chan string, version string) {
	t.Helper()
	select {
	case v := <-got:
		if v != version {
			t.Fatalf("installed %s, want %s", v, version)
		}
	case <-time.After(10 * time.Second):
		t.Fatalf("%s was not installed", version)
	}
}

// 8.0.1 is downloaded and waits, 8.0.2 comes out: nobody has to update twice.
func TestNewerUpdateReplacesTheWaitingOne(t *testing.T) {
	f := &feedOf{version: "8.0.1"}
	u, applied := newerUpdater(t, f)
	u.check(false)
	u.waitFor(t, "ready", "8.0.1")
	first := u.ready.File

	// Nothing new, and no answer: it stays on offer.
	if st := u.check(false); st.Phase != "ready" || st.Version != "8.0.1" {
		t.Fatalf("nothing new: %+v", st)
	}
	f.version = ""
	if st := u.check(true); st.Phase != "ready" || st.Version != "8.0.1" || u.retryAt.IsZero() {
		t.Fatalf("no answer: %+v", st)
	}

	// The automatic check fetches the newer one, and the old file goes.
	f.version = "8.0.2"
	u.check(false)
	u.waitFor(t, "ready", "8.0.2")
	if _, err := os.Stat(first); !os.IsNotExist(err) {
		t.Fatalf("the old installer is still there: %v", err)
	}

	// 重启并更新 finds 8.0.3 by itself.
	f.version = "8.0.3"
	if err := u.applyNewest(); err != nil {
		t.Fatal(err)
	}
	wantApplied(t, applied, "8.0.3")
}

// Without an answer, or when the newer one can't be fetched, 重启并更新
// installs what is there.
func TestRestartInstallsWhatIsThere(t *testing.T) {
	for name, change := range map[string]func(*feedOf){
		"no answer":       func(f *feedOf) { f.version = "" },
		"broken download": func(f *feedOf) { f.version, f.broken = "8.0.2", true },
	} {
		t.Run(name, func(t *testing.T) {
			f := &feedOf{version: "8.0.1"}
			u, applied := newerUpdater(t, f)
			u.check(false)
			u.waitFor(t, "ready", "8.0.1")
			change(f)
			if err := u.applyNewest(); err != nil {
				t.Fatal(err)
			}
			wantApplied(t, applied, "8.0.1")
		})
	}
}

// 自动下载更新 off: the newer version is announced in place of the waiting one.
func TestNewerUpdateOnlyAnnounced(t *testing.T) {
	f := &feedOf{version: "8.0.1"}
	u, _ := newerUpdater(t, f)
	u.check(false)
	u.waitFor(t, "ready", "8.0.1")
	_ = u.api.store.Update(func(st *store.State) { st.Settings.UpdateDownloadOff = true })
	f.version = "8.0.2"
	if st := u.check(false); st.Phase != "available" || st.Version != "8.0.2" || !st.Installable {
		t.Fatalf("%+v", st)
	}
}

// After a restart the waiting version is offered, and a newer one looked for
// at once, however long the next check is away.
func TestWaitingUpdateIsCheckedAfterStart(t *testing.T) {
	f := &feedOf{version: "8.0.1"}
	u, _ := newerUpdater(t, f)
	u.check(false)
	u.waitFor(t, "ready", "8.0.1")
	u2 := &updater{api: u.api, hc: u.hc, dir: u.dir, canInstall: true}
	u2.restore()
	if st := u2.snapshot(); st.Phase != "ready" || st.Version != "8.0.1" || !u2.due(time.Now()) {
		t.Fatalf("after the start: %+v, due %v", st, u2.due(time.Now()))
	}
	u2.check(false)
	if u2.due(time.Now()) {
		t.Fatal("checked: not due again")
	}
}
