package service

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"sync/atomic"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// While the app is open a server is read again when its time has come, and
// only then; one that fails keeps its films and isn't asked at every look.
func TestRescanDueSources(t *testing.T) {
	var asked, films atomic.Int32
	var broken atomic.Bool
	films.Store(1)
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked.Add(1)
		if broken.Load() {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		w.WriteHeader(http.StatusMultiStatus)
		_, _ = fmt.Fprint(w, `<?xml version="1.0"?><d:multistatus xmlns:d="DAV:">`)
		for i := range films.Load() {
			_, _ = fmt.Fprintf(w, `<d:response><d:href>/films/Film.%d.2020.mkv</d:href><d:propstat><d:prop><d:getcontentlength>5</d:getcontentlength><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>`, i)
		}
		_, _ = fmt.Fprint(w, `</d:multistatus>`)
	}))
	defer ts.Close()
	u, _ := url.Parse(ts.URL)
	port, _ := strconv.Atoi(u.Port())
	a := newTestAPI(t)
	a.gateway = &vfs.Gateway{BaseURL: "http://127.0.0.1:1"}
	set := func(rescan string) {
		_ = a.store.Update(func(st *store.State) {
			st.Settings.SearchIndexOff = true
			st.Servers = []store.MountServer{vfs.NormalizeServer(store.MountServer{ID: "due-test", Name: "w", Protocol: "WebDAV", Scheme: "http", Host: u.Hostname(), Port: port, Path: "films", LibraryPaths: []string{"/"}, Rescan: rescan})}
		})
	}
	// age makes what is known of the server that old.
	age := func(d time.Duration) {
		notes := scanNotes(a.store.AccountDir())
		n := notes["due-test"]
		n.At = time.Now().Add(-d).UnixMilli()
		notes["due-test"] = n
		a.writeLibraryCache(a.store.AccountDir(), a.GetCachedLibrary(), notes)
	}
	forget := func() { rescanTries.Lock(); delete(rescanTries.at, "due-test"); rescanTries.Unlock() }
	set("1h")
	if l := a.ScanAllSources(); len(l) != 1 {
		t.Fatalf("first scan: %d films", len(l))
	}
	films.Store(2)
	asked.Store(0)
	age(59 * time.Minute)
	if l := a.RescanDueSources(); l != nil || asked.Load() != 0 {
		t.Fatalf("before its time: %d films, asked %d times", len(l), asked.Load())
	}
	age(61 * time.Minute)
	if l := a.RescanDueSources(); len(l) != 2 {
		t.Fatalf("at its time: %d films", len(l))
	}
	if l := a.RescanDueSources(); l != nil {
		t.Fatal("read again at once")
	}

	broken.Store(true)
	forget()
	age(2 * time.Hour)
	if l := a.RescanDueSources(); l != nil {
		t.Fatal("a failure gave a library")
	}
	n := asked.Load()
	if a.RescanDueSources(); asked.Load() != n {
		t.Error("a server that fails is asked at every look")
	}
	if l := a.GetCachedLibrary(); len(l) != 2 {
		t.Errorf("a failure left %d films", len(l))
	}

	// 每次打开 and 只手动 mean that.
	broken.Store(false)
	for _, r := range []string{"start", "manual", ""} {
		set(r)
		forget()
		age(9000 * time.Hour)
		if l := a.RescanDueSources(); l != nil {
			t.Errorf("%q: read while open", r)
		}
	}
}
