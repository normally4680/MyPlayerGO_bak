package vfs

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"path"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// A server with many libraries gets a few requests at a time, and the home
// page's first part doesn't wait for how much each library holds.
func TestHomeInParts(t *testing.T) {
	const libs = 39
	var now, most, counts, latest atomic.Int32
	srv := mbFake(t, "Emby", func(w http.ResponseWriter, r *http.Request) {
		n := now.Add(1)
		defer now.Add(-1)
		for m := most.Load(); n > m && !most.CompareAndSwap(m, n); m = most.Load() {
		}
		time.Sleep(5 * time.Millisecond)
		q := r.URL.Query()
		switch {
		case r.URL.Path == "/Users/u1/Views":
			var items []map[string]any
			for i := range libs {
				items = append(items, map[string]any{"Id": fmt.Sprint("v", i), "Name": fmt.Sprint("L", i), "CollectionType": []string{"movies", "tvshows"}[i%2]})
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"Items": items})
		case strings.HasSuffix(r.URL.Path, "/Items/Latest"):
			latest.Add(1)
			fmt.Fprintf(w, `[{"Id":"n-%s","Type":"Movie","Name":"New","ImageTags":{"Primary":"t&1"}}]`, q.Get("ParentId"))
		case q.Get("Limit") == "0":
			counts.Add(1)
			if q.Get("ParentId") == "v2" {
				w.WriteHeader(500)
				return
			}
			fmt.Fprint(w, `{"TotalRecordCount":7}`)
		default:
			fmt.Fprint(w, `{"Items":[]}`)
		}
	})
	h, err := MediaServerHome(srv, "http://gw")
	if err != nil || len(h.Views) != libs || len(h.Latest) != homeShelves || len(h.Pending) != libs-homeShelves || !h.NeedCounts {
		t.Fatalf("first part: %v, views %d, latest %d, pending %d", err, len(h.Views), len(h.Latest), len(h.Pending))
	}
	if counts.Load() != 0 || latest.Load() != homeShelves {
		t.Fatalf("the first part asked for %d counts and %d rows", counts.Load(), latest.Load())
	}
	if u := h.Latest[0].Items[0].PosterURL; !strings.Contains(u, "tag=t%261") {
		t.Fatalf("poster without its tag: %s", u)
	}
	most.Store(0)
	rows, err := MediaServerLatest(srv, "http://gw", h.Pending)
	if err != nil || len(rows) != len(h.Pending) {
		t.Fatalf("rows: %d, %v", len(rows), err)
	}
	for i, id := range h.Pending {
		if len(rows[i]) != 1 || rows[i][0].ID != "n-"+id {
			t.Fatalf("row %d of %s: %+v", i, id, rows[i])
		}
	}
	var ask []MSViewCount
	for _, v := range h.Views {
		ask = append(ask, MSViewCount{ID: v.ID, Type: v.CollectionType})
	}
	got, err := MediaServerViewCounts(srv, ask)
	if err != nil || got[0] != (MSViewCount{ID: "v0", Type: "movies", Items: 7, OK: true}) || got[1] != (MSViewCount{ID: "v1", Type: "tvshows", Items: 7, Episodes: 7, OK: true}) || got[2].OK {
		t.Fatalf("counts: %v %+v", err, got[:3])
	}
	if m := most.Load(); m > msAtOnce {
		t.Fatalf("%d requests at once", m)
	}
}

// The server hears of a pause, and that playback goes on.
func TestReportPaused(t *testing.T) {
	var path string
	var body map[string]any
	srv := mbFake(t, "Emby", func(w http.ResponseWriter, r *http.Request) {
		path, body = r.URL.Path, nil
		_ = json.NewDecoder(r.Body).Decode(&body)
	})
	for _, c := range []struct {
		state PlayState
		path  string
		pause any
	}{
		{PlayProgress, "/Sessions/Playing/Progress", false},
		{PlayPaused, "/Sessions/Playing/Progress", true},
		{PlayResumed, "/Sessions/Playing/Progress", false},
		{PlayStopped, "/Sessions/Playing/Stopped", nil},
	} {
		if err := ReportPlayback(srv, "9", 12.5, c.state); err != nil {
			t.Fatal(err)
		}
		if path != c.path || body["IsPaused"] != c.pause || body["PositionTicks"] != 125000000.0 || c.pause != nil && body["EventName"] != string(c.state) {
			t.Errorf("%s: %s %v", c.state, path, body)
		}
	}
}

// It hears that playback begins, of which version, and in which session.
func TestReportStart(t *testing.T) {
	var path string
	var body map[string]any
	srv := mbFake(t, "Jellyfin", func(w http.ResponseWriter, r *http.Request) {
		if path, body = r.URL.Path, nil; !strings.Contains(r.Header.Get("X-Emby-Authorization"), "DeviceId=") {
			t.Errorf("no device: %q", r.Header.Get("X-Emby-Authorization"))
		}
		_ = json.NewDecoder(r.Body).Decode(&body)
	})
	report := func(state PlayState, wantPath string, source, session any) {
		t.Helper()
		if err := ReportPlayback(srv, "9", 1, state); err != nil {
			t.Fatal(err)
		}
		if path != wantPath || body["MediaSourceId"] != source || body["PlaySessionId"] != session {
			t.Errorf("%s: %s %v", state, path, body)
		}
	}
	report(PlayStarted, "/Sessions/Playing", nil, nil)
	stream := func(source string) string { return "http://x/emby/Videos/9/stream?static=true&MediaSourceId=" + source }
	NotePlaying(srv, "8", stream("other")) // of another item
	report(PlayStarted, "/Sessions/Playing", nil, nil)
	NotePlaying(srv, "9", stream("ms9"))
	report(PlayStarted, "/Sessions/Playing", "ms9", nil)
	mbPlays.Store(mbPlayKey(srv, "9"), mbPlay{source: "ms9", session: "ps9"}) // as ResolveStrm does
	NotePlaying(srv, "9", stream("ms9"))
	report(PlayProgress, "/Sessions/Playing/Progress", "ms9", "ps9")
	report(PlayStopped, "/Sessions/Playing/Stopped", "ms9", "ps9")
	NotePlaying(srv, "9", stream("ms9b")) // the other version, asked nothing
	report(PlayStarted, "/Sessions/Playing", "ms9b", nil)
}

// Emby takes no report without a session: a film that wasn't asked for before
// gets one, the same until it stops and another when it plays again.
func TestReportEmbySession(t *testing.T) {
	var got []string
	asked, broken := 0, false
	srv := mbFake(t, "Emby", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/Items/9/PlaybackInfo" {
			if asked++; broken {
				http.Error(w, "no", 500)
				return
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"PlaySessionId": fmt.Sprint("ps", asked), "MediaSources": []any{map[string]any{"Id": "ms9"}}})
			return
		}
		var body map[string]any
		_ = json.NewDecoder(r.Body).Decode(&body)
		id, _ := body["PlaySessionId"].(string)
		if id == "" && !strings.HasSuffix(r.URL.Path, "/Stopped") { // as 4.9.5 does
			http.Error(w, "Value cannot be null. (Parameter 'key')", 400)
			return
		}
		got = append(got, fmt.Sprint(path.Base(r.URL.Path), " ", id, " ", body["MediaSourceId"]))
		w.WriteHeader(204)
	})
	play := func(states ...PlayState) string {
		t.Helper()
		got = nil
		for _, s := range states {
			if err := ReportPlayback(srv, "9", 1, s); err != nil {
				t.Fatal(s, err)
			}
		}
		return strings.Join(got, ", ")
	}
	all := []PlayState{PlayStarted, PlayProgress, PlayPaused, PlayStopped}
	if s := play(all...); s != "Playing ps1 ms9, Progress ps1 ms9, Progress ps1 ms9, Stopped ps1 ms9" {
		t.Error(s)
	}
	NotePlaying(srv, "9", "http://x/Videos/9/stream?MediaSourceId=ms9")
	if s := play(all...); s != "Playing ps2 ms9, Progress ps2 ms9, Progress ps2 ms9, Stopped ps2 ms9" || asked != 2 {
		t.Error("again:", s, asked)
	}
	mbPlays.Store(mbPlayKey(srv, "9"), mbPlay{source: "ms9", session: "strm"}) // as ResolveStrm does
	if s := play(PlayStarted, PlayProgress); s != "Playing strm ms9, Progress strm ms9" || asked != 2 {
		t.Error("a .strm:", s, asked)
	}
	mbPlays.Delete(mbPlayKey(srv, "9"))
	if s := play(PlayStopped); s != "Stopped  <nil>" || asked != 2 {
		t.Error("nothing to stop:", s, asked)
	}
	broken = true
	play(all...)
	if one := strings.Fields(got[0])[1]; len(one) < 20 || !strings.Contains(got[3], one) || asked != 3 {
		t.Error("the server gives none:", got, asked)
	}
}

func TestWithoutPlaySession(t *testing.T) {
	for in, want := range map[string]string{
		"http://x/videos/7/original.mkv?MediaSourceId=a&PlaySessionId=b": "http://x/videos/7/original.mkv?MediaSourceId=a",
		"http://x/a.mkv?sign=%2Fb%3D&t=1":                                "http://x/a.mkv?sign=%2Fb%3D&t=1",
		`C:\films\a.mkv`:                                                 `C:\films\a.mkv`,
	} {
		if got := WithoutPlaySession(in); got != want {
			t.Errorf("%s: %s", in, got)
		}
	}
}

// A 403 is the server turning this player away, not a wrong password, and
// says what the server said.
func TestRefusedClient(t *testing.T) {
	said := "UA Banned\n"
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(403)
		_, _ = io.WriteString(w, said)
	}))
	defer ts.Close()
	srv := serverFor("Emby", ts.URL)
	srv.ID, srv.Username, srv.Password = "refused", "alice", "secret"
	check := func(want string) {
		t.Helper()
		_, e1 := mbPublicInfo(srv)
		_, e2 := mbAuth(store.MountServer(srv), true)
		for _, err := range []error{e1, e2} {
			ue, ok := err.(*UserError)
			if !ok || ue.Detail != want || !strings.Contains(ue.Message, "User-Agent") {
				t.Errorf("%v, want %q", err, want)
			}
		}
	}
	check("HTTP 403: UA Banned")
	said = "<html><h1>403 Forbidden</h1></html>"
	check("HTTP 403")
}

// The gateway passes a picture's tag on to the server.
func TestImageProxyTag(t *testing.T) {
	var asked string
	srv := mbFake(t, "Emby", func(w http.ResponseWriter, r *http.Request) { asked = r.URL.Query().Get("tag") })
	st := store.NewManager(t.TempDir())
	_ = st.Update(func(s *store.State) { s.Servers = []store.MountServer{srv} })
	g := &Gateway{store: st}
	g.handleImageProxy(httptest.NewRecorder(), httptest.NewRequest("GET", mbImage(srv, "", mbSession{token: "k"}, "5", "Backdrop", "a&b"), nil))
	if asked != "a&b" {
		t.Fatalf("tag %q", asked)
	}
}
