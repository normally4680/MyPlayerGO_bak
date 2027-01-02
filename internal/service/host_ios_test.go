package service

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/fonts"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/iptv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// These run in a simulator: ios/scripts/test-go.sh.

// hostApp is the backend as the iOS app starts it; loads gets what the
// Swift player is asked to open.
func hostApp(t *testing.T) (*AppAPI, chan HostMedia) {
	t.Helper()
	dir := t.TempDir()
	st := store.NewManagerAt(dir, dir)
	gw, err := vfs.StartGateway(st)
	if err != nil {
		t.Fatal(err)
	}
	fi := fonts.NewIndexer(filepath.Join(dir, "font-stage"))
	a := NewAppAPI(st, fi, gw, mpv.NewController(dir, st, fi), false)
	loads := make(chan HostMedia, 16)
	mygo.Host.Emit = func(name string, payload []byte) {
		if name == HostLoadEvent.Name() {
			var m HostMedia
			_ = json.Unmarshal(payload, &m)
			loads <- m
		}
	}
	a.HostInit()
	liveReset()
	t.Cleanup(func() { a.HostClose(); liveReset(); time.Sleep(200 * time.Millisecond) })
	return a, loads
}

func loaded(t *testing.T, what string, loads chan HostMedia, url string) {
	t.Helper()
	select {
	case m := <-loads:
		if m.URL != url && m.Path != url {
			t.Fatalf("%s: opened %q %q", what, m.URL, m.Path)
		}
	case <-time.After(4 * time.Second):
		t.Fatalf("%s: the player wasn't asked to open anything", what)
	}
}

func nothing(t *testing.T, what string, loads chan HostMedia) {
	t.Helper()
	select {
	case m := <-loads:
		t.Fatalf("%s: opened %q", what, m.URL)
	case <-time.After(1500 * time.Millisecond):
	}
}

func channelOf(id string) iptv.Channel {
	return iptv.Channel{ID: id, Name: id, URL: "http://127.0.0.1:1/" + id + ".m3u8"}
}

func watch(t *testing.T, a *AppAPI, id string) {
	t.Helper()
	if _, err := a.playChannel(channelOf(id), ""); err != nil {
		t.Fatalf("channel %s: %v", id, err)
	}
}

func quickly(t *testing.T, what string, f func()) {
	t.Helper()
	done := make(chan struct{})
	go func() { f(); close(done) }()
	select {
	case <-done:
	case <-time.After(5 * time.Second):
		t.Fatalf("%s hangs", what)
	}
}

// A channel can be the first thing that plays; then anything after anything,
// also with the player closed in between.
func TestHostPlaysInAnyOrder(t *testing.T) {
	a, loads := hostApp(t)
	film := mpv.PlayRequest{Path: "http://127.0.0.1:1/film.mkv", Title: "Film", ServerID: "url"}
	watch(t, a, "one")
	loaded(t, "the first channel", loads, channelOf("one").URL)
	watch(t, a, "two")
	loaded(t, "the second channel", loads, channelOf("two").URL)
	if err := a.HostPlay(film); err != nil {
		t.Fatal(err)
	}
	loaded(t, "a film after a channel", loads, film.Path)
	for range 3 {
		a.HostClose()
		watch(t, a, "one")
		loaded(t, "a channel after closing", loads, channelOf("one").URL)
		a.HostClose()
		if err := a.HostPlay(film); err != nil {
			t.Fatal(err)
		}
		loaded(t, "a film after closing", loads, film.Path)
	}
}

// Nothing starts by itself once the player is closed.
func TestHostReconnectAfterClosing(t *testing.T) {
	a, loads := hostApp(t)
	watch(t, a, "one")
	loaded(t, "the channel", loads, channelOf("one").URL)
	reconnect := func() {
		live.mu.Lock()
		live.st, live.phase = IptvLiveState{ChannelID: "one", Max: liveMaxTries}, "wait"
		g := live.gen
		live.mu.Unlock()
		quickly(t, "reconnecting", func() { a.liveReconnect("one", g) })
	}
	reconnect()
	loaded(t, "reconnecting while it is open", loads, channelOf("one").URL)
	a.HostClose()
	reconnect()
	nothing(t, "reconnecting at once after closing", loads)
	reconnect()
	nothing(t, "reconnecting later", loads)
	if a.mpv.IsRunning() {
		t.Error("the controller runs after closing")
	}
	watch(t, a, "two")
	loaded(t, "another channel", loads, channelOf("two").URL)
}

// The connection to the player broke while the player was open.
func TestHostPlaysAfterBrokenConnection(t *testing.T) {
	a, loads := hostApp(t)
	watch(t, a, "one")
	loaded(t, "the channel", loads, channelOf("one").URL)
	a.mpv.Stop()
	watch(t, a, "two")
	loaded(t, "after it broke", loads, channelOf("two").URL)
}

// What would need a real mpv says so.
func TestHostHasNoMpv(t *testing.T) {
	a, loads := hostApp(t)
	check := func(when string) {
		quickly(t, "Probe "+when, func() {
			if _, err := a.mpv.Probe("http://127.0.0.1:1/film.mkv"); err == nil {
				t.Errorf("Probe %s: no error", when)
			}
		})
		quickly(t, "Thumbnail "+when, func() {
			if _, err := a.mpv.Thumbnail(3); err == nil {
				t.Errorf("Thumbnail %s: no error", when)
			}
		})
		quickly(t, "HTTPDiscs "+when, func() { _ = a.mpv.HTTPDiscs() })
		if a.mpv.Exe() != "" {
			t.Errorf("there is an mpv %s: %s", when, a.mpv.Exe())
		}
	}
	check("before anything plays")
	quickly(t, "Launch without a player", func() {
		if _, err := a.mpv.Launch(mpv.PlayRequest{Path: "http://127.0.0.1:1/x.mkv"}, 1); err == nil {
			t.Error("Launch without a player: no error")
		}
	})
	watch(t, a, "one")
	loaded(t, "the channel", loads, channelOf("one").URL)
	check("while a channel plays")
}

// An app ended between taking a cloud account and giving it its server: the
// server comes from the account it was found through, once.
func TestHostRestoreSyncServer(t *testing.T) {
	a := newTestAPI(t)
	srv := store.MountServer{ID: "srv-nas", Name: "NAS", Protocol: "WebDAV", Host: "127.0.0.1", Username: "u", Password: "p"}
	if err := a.store.Update(func(st *store.State) { st.Servers = append(st.Servers, srv) }); err != nil {
		t.Fatal(err)
	}
	if HostRestoreSyncServer(a) {
		t.Fatal("an account that doesn't sync got a server")
	}
	p, err := a.store.CreateAccount(store.LocalProfile{Username: "anna", Name: "anna", SyncEnabled: true, SyncServerID: "srv-nas", SyncFolder: "/x", SyncError: "gone"}, false)
	if err != nil {
		t.Fatal(err)
	}
	if err := a.store.SwitchAccount(p.ID); err != nil {
		t.Fatal(err)
	}
	if n := len(a.store.Snapshot().Servers); n != 0 {
		t.Fatalf("the new account has %d servers already", n)
	}
	if !HostRestoreSyncServer(a) {
		t.Fatal("not restored")
	}
	got, ok := serverIn(a.store.Snapshot(), "srv-nas")
	if !ok || got.Password != "p" {
		t.Fatalf("server %+v %v", got, ok)
	}
	if q, _ := a.activeProfile(); q.SyncError != "" {
		t.Fatalf("still says %q", q.SyncError)
	}
	if HostRestoreSyncServer(a) || len(a.store.Snapshot().Servers) != 1 {
		t.Fatal("restored twice")
	}
}

// Emby 4.9.5 refuses every report without a play session (#60): what the
// phone plays has one from the start to the end, the same all along.
func TestHostReportsWithASession(t *testing.T) {
	type report struct {
		path, session, source string
	}
	told := make(chan report, 20)
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch p := strings.TrimPrefix(r.URL.Path, "/emby"); {
		case p == "/Users/AuthenticateByName":
			_, _ = w.Write([]byte(`{"AccessToken":"t","User":{"Id":"u"}}`))
		case p == "/Items/9/PlaybackInfo":
			_, _ = w.Write([]byte(`{"MediaSources":[{"Id":"ms9","Path":"/films/a.mkv","Protocol":"File","Container":"mkv"}],"PlaySessionId":"given"}`))
		case strings.HasSuffix(p, "/Items/9"):
			_, _ = w.Write([]byte(`{"Id":"9","Path":"/films/a.mkv","MediaSources":[{"Id":"ms9","Path":"/films/a.mkv","Protocol":"File","Container":"mkv"}]}`))
		case strings.HasPrefix(p, "/Sessions/Playing"):
			var b struct {
				PlaySessionID string `json:"PlaySessionId"`
				MediaSourceID string `json:"MediaSourceId"`
			}
			_ = json.NewDecoder(r.Body).Decode(&b)
			if b.PlaySessionID == "" {
				w.WriteHeader(http.StatusBadRequest)
			}
			told <- report{p, b.PlaySessionID, b.MediaSourceID}
		default:
			_, _ = w.Write([]byte(`{}`))
		}
	}))
	defer s.Close()
	a, loads := hostApp(t)
	srv := vfs.NormalizeServer(store.MountServer{ID: "emby", Protocol: "Emby", Address: s.URL, Username: "u", Password: "p"})
	if err := a.store.Update(func(st *store.State) { st.Servers = []store.MountServer{srv} }); err != nil {
		t.Fatal(err)
	}
	film := mpv.PlayRequest{Path: s.URL + "/Videos/9/stream?static=true&MediaSourceId=ms9", Title: "Film", ServerID: "emby", ReportItemID: "9"}
	if err := a.HostPlay(film); err != nil {
		t.Fatal(err)
	}
	select {
	case <-loads:
	case <-time.After(5 * time.Second):
		t.Fatal("the player wasn't asked to open the film")
	}
	next := func(want string) {
		t.Helper()
		select {
		case r := <-told:
			if r != (report{want, "given", "ms9"}) {
				t.Errorf("%s: told %+v", want, r)
			}
		case <-time.After(5 * time.Second):
			t.Errorf("%s: nothing was told", want)
		}
	}
	path := a.mpv.Snapshot().Path
	state := func(playing bool, pos float64) {
		b, _ := json.Marshal(map[string]any{"path": path, "loading": false, "playing": playing, "timePos": pos, "duration": 3600, "tracks": []map[string]any{{"id": 1, "type": "video"}, {"id": 1, "type": "audio"}}})
		if err := a.HostState(b, false); err != nil {
			t.Fatal(err)
		}
	}
	state(true, 30)
	next("/Sessions/Playing")
	state(false, 40)
	next("/Sessions/Playing/Progress")
	a.HostClose()
	next("/Sessions/Playing/Stopped")
}

// A phone writes nothing next to the films, whatever a PC's configuration
// that was taken over says.
func TestHostWritesNoNfo(t *testing.T) {
	a, _ := hostApp(t)
	if err := a.store.Update(func(st *store.State) { st.Settings.SaveNfo = true }); err != nil {
		t.Fatal(err)
	}
	q := a.meta().nfo
	q.sync()
	q.add("local|/films/a.mkv", scrape.BesideWrite)
	q.mu.Lock()
	defer q.mu.Unlock()
	if q.on() || q.st.On || len(q.st.Queue) > 0 || len(q.order) > 0 {
		t.Errorf("%+v, %v", q.st, q.order)
	}
}

// A .strm of a share is opened at the address in it, with what it says to
// send; one on the phone may point to a file here.
func TestHostStrm(t *testing.T) {
	const target = "http://films.example/a%20film.mkv"
	dav := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch filepath.Base(r.URL.Path) {
		case "film.strm":
			_, _ = w.Write([]byte("#EXTVLCOPT:http-user-agent=Box/2\n#EXTVLCOPT:http-referrer=http://films.example/\nhttp://films.example/a film.mkv\n"))
		case "camera.strm":
			_, _ = w.Write([]byte("rtsp://films.example/live"))
		case "pc.strm":
			_, _ = w.Write([]byte(`D:\films\a.mkv`))
		default:
			http.NotFound(w, r)
		}
	}))
	defer dav.Close()
	a, loads := hostApp(t)
	u, _ := url.Parse(dav.URL)
	port, _ := strconv.Atoi(u.Port())
	if err := a.store.Update(func(st *store.State) {
		st.Servers = append(st.Servers, store.MountServer{ID: "dav", Name: "dav", Protocol: "WebDAV", Scheme: "http", Host: u.Hostname(), Port: port, Path: "/"})
	}); err != nil {
		t.Fatal(err)
	}
	opened := func(req mpv.PlayRequest) HostMedia {
		t.Helper()
		if err := a.HostPlay(req); err != nil {
			t.Fatal(err)
		}
		select {
		case m := <-loads:
			return m
		case <-time.After(4 * time.Second):
			t.Fatal("the player wasn't asked to open anything")
		}
		return HostMedia{}
	}
	at := dav.URL + "/film.strm"
	m := opened(mpv.PlayRequest{Path: at, ServerID: "dav"})
	if m.Kind != "url" || m.URL != target || m.Headers["User-Agent"] != "Box/2" || m.Headers["Referer"] != "http://films.example/" {
		t.Errorf("a share's .strm: %s %q %v", m.Kind, m.URL, m.Headers)
	}
	if m.Request.DisplayPath != at {
		t.Errorf("the history would keep %q", m.Request.DisplayPath)
	}
	if err := a.HostPlay(mpv.PlayRequest{Path: dav.URL + "/pc.strm", ServerID: "dav"}); err == nil || !strings.Contains(err.Error(), i18n.T("vfs.err.strmNoVideo")) {
		t.Errorf("a path of a PC: %v", err)
	}
	if err := a.HostPlay(mpv.PlayRequest{Path: dav.URL + "/camera.strm", ServerID: "dav"}); err == nil || !strings.Contains(err.Error(), i18n.T("vfs.err.strmUnsupported")) {
		t.Errorf("a protocol the engine doesn't have: %v", err)
	}

	dir := t.TempDir()
	film := filepath.Join(dir, "here.mp4")
	_ = os.WriteFile(film, []byte("x"), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "a.strm"), []byte("here.mp4"), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "b.strm"), []byte(target), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "c.strm"), []byte("gone.mp4"), 0o644)
	if m := opened(mpv.PlayRequest{Path: filepath.Join(dir, "a.strm"), ServerID: "local"}); m.Kind != "file" || m.Path != film {
		t.Errorf("a file beside it: %s %q", m.Kind, m.Path)
	}
	if m := opened(mpv.PlayRequest{Path: filepath.Join(dir, "b.strm"), ServerID: "local"}); m.Kind != "url" || m.URL != target {
		t.Errorf("an address in a file here: %s %q", m.Kind, m.URL)
	}
	if err := a.HostPlay(mpv.PlayRequest{Path: filepath.Join(dir, "c.strm"), ServerID: "local"}); err == nil || !strings.Contains(err.Error(), i18n.T("vfs.err.strmMissingTarget")) {
		t.Errorf("a file that isn't there: %v", err)
	}
}
