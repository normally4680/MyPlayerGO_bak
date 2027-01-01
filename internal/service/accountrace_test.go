package service

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// A slow server of the account being left: what it answers after the switch
// belongs to that account, not to the one shown by then.
func TestScanOutlivesAccountSwitch(t *testing.T) {
	asked, answer := make(chan struct{}, 8), make(chan struct{})
	slow := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		select {
		case asked <- struct{}{}:
		default:
		}
		<-answer
		w.Header().Set("Content-Type", "application/xml")
		w.WriteHeader(http.StatusMultiStatus)
		_, _ = w.Write([]byte(`<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"><d:response><d:href>/films/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/films/Of.Alice.2020.mkv</d:href><d:propstat><d:prop><d:getcontentlength>5</d:getcontentlength><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>`))
	}))
	defer slow.Close()
	u, _ := url.Parse(slow.URL)
	port, _ := strconv.Atoi(u.Port())
	pc := newLocalPC(t)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) {
			s.Settings.AccountEnabled = true
			s.Servers = []store.MountServer{vfs.NormalizeServer(store.MountServer{ID: "slow", Name: "slow", Protocol: "WebDAV", Scheme: "http", Host: u.Hostname(), Port: port, Path: "films", LibraryPaths: []string{"/"}})}
		})
		first := a.store.AccountDir()
		got := make(chan []vfs.MediaItem)
		go func() { got <- a.ScanAllSources() }()
		<-asked
		if _, err := a.AccountCreate(store.LocalProfile{Name: "Bob"}, true); err != nil {
			t.Fatal(err)
		}
		second := a.store.AccountDir()
		if first == second {
			t.Fatal("no switch")
		}
		close(answer)
		if items := <-got; len(items) != 0 {
			t.Errorf("Bob's page got %d of Alice's films", len(items))
		}
		if b, _ := os.ReadFile(filepath.Join(second, "library-cache.json")); strings.Contains(string(b), "Of.Alice") {
			t.Error("Alice's films are in Bob's cache")
		}
		if b, _ := os.ReadFile(filepath.Join(first, "library-cache.json")); !strings.Contains(string(b), "Of.Alice") {
			t.Errorf("Alice's scan is lost: %s", b)
		}
	})
}

// Marked as watched in one account, told to that account's Trakt and Bangumi
// although another is in use by then.
func TestMarkOutlivesAccountSwitch(t *testing.T) {
	pc := newLocalPC(t)
	pc.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) { s.Settings.AccountEnabled = true })
		to, dir := a.outsideDirs(), a.store.AccountDir()
		if to.trakt != a.traktDir() || to.bgm != a.bgmDir() {
			t.Fatalf("%+v", to)
		}
		if _, err := a.AccountCreate(store.LocalProfile{Name: "Bob"}, true); err != nil {
			t.Fatal(err)
		}
		if !strings.HasPrefix(to.trakt, dir) || to.trakt == a.traktDir() || to.bgm == a.bgmDir() {
			t.Errorf("the folders followed the switch: %+v", to)
		}
	})
}
