package service

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
)

// Opt in with a short synthetic MP4, a MediaInfo runtime root and mpv on PATH.
// The loopback server rejects any probe that omits the playback headers.
func TestStrmProbeHeaders(t *testing.T) {
	sample, root := os.Getenv("MPG_STRM_TEST_MP4"), os.Getenv("MPG_STRM_TEST_ROOT")
	if sample == "" || root == "" {
		t.Skip("set MPG_STRM_TEST_MP4 and MPG_STRM_TEST_ROOT")
	}
	t.Setenv("MPG_NO_MEDIAINFO", "")
	a := newTestAPI(t)
	a.store.PortableRoot = root
	a.mpv = mpv.NewController(t.TempDir(), nil, nil)
	for _, tc := range []struct{ name, ref, engine string }{
		{"user agent", "", "MediaInfo"},
		{"user agent and referer", "https://origin.invalid/watch", "mpv"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var accepted, rejected atomic.Int32
			ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if r.UserAgent() != "TestPlayer/1.0" || r.Referer() != tc.ref {
					rejected.Add(1)
					w.WriteHeader(http.StatusForbidden)
					return
				}
				accepted.Add(1)
				http.ServeFile(w, r, sample)
			}))
			defer ts.Close()
			p := filepath.Join(t.TempDir(), "probe.strm")
			link := ts.URL + "/clip.mp4|User-Agent=TestPlayer%2F1.0&Referer=" + tc.ref
			if err := os.WriteFile(p, []byte(link), 0600); err != nil {
				t.Fatal(err)
			}
			res, err := a.ProbeMedia("local", p)
			if err != nil {
				t.Fatal(err)
			}
			if res.Report != nil {
				t.Logf("%s: %d accepted, %d rejected", res.Report.Engine, accepted.Load(), rejected.Load())
			}
			if res.Video == nil || res.Report == nil || !strings.HasPrefix(res.Report.Engine, tc.engine) || accepted.Load() == 0 || rejected.Load() != 0 {
				t.Fatalf("expected %s video, accepted=%d rejected=%d, video=%v report=%v", tc.engine, accepted.Load(), rejected.Load(), res.Video, res.Report != nil)
			}
		})
	}
}
