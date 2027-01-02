package service

import (
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"slices"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// Family Guy S12E08. The series ID belongs to S01, and TMDB 1434
// has no mapping in the bundled table.
func TestBangumiEmbySeason(t *testing.T) {
	const episode = `{"Type":"Episode","SeriesId":"show","SeasonId":"s12","ParentIndexNumber":12,"IndexNumber":8,"ProviderIds":{"Bangumi":"487582"}}`
	mux := http.NewServeMux()
	for path, body := range map[string]string{
		"/Users/u/Items/five":       `{"Type":"Episode","SeriesId":"show","ParentIndexNumber":12,"IndexNumber":5}`,
		"/Users/AuthenticateByName": `{"AccessToken":"test","User":{"Id":"u"}}`,
		"/Users/u/Items/show":       `{"Type":"Series","ProviderIds":{"Tmdb":"1434","Bangumi":"123735"}}`,
		"/Users/u/Items/s12":        `{"Type":"Season","SeriesId":"show","IndexNumber":12,"ProviderIds":{"Bangumi":"126512"}}`,
		"/Users/u/Items/ep":         episode,
		"/Users/u/Items/ambiguous":  `{"Type":"Episode","SeriesId":"show","SeasonId":"s12","ParentIndexNumber":12,"IndexNumber":7}`,
		"/Users/u/Items/wrong":      `{"Type":"Episode","SeriesId":"show","SeasonId":"s12","ParentIndexNumber":12,"IndexNumber":8,"ProviderIds":{"Bangumi":"487583"}}`,
		"/Shows/show/Episodes":      `{"Items":[` + episode + `,{"Type":"Episode","SeriesId":"show","SeasonId":"s12","ParentIndexNumber":12,"IndexNumber":9,"ProviderIds":{"Bangumi":"487582"}}],"TotalRecordCount":2}`,
	} {
		mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) { fmt.Fprint(w, body) })
	}
	emby := httptest.NewServer(mux)
	defer emby.Close()
	srv := store.MountServer{ID: "emby", Protocol: "Emby", Scheme: "http", Host: "127.0.0.1", Port: emby.Listener.Addr().(*net.TCPAddr).Port, Username: "test", Password: "test"}
	f := &fakeBangumi{n: 7, kind: map[int]int{}, seen: map[int]bool{}}
	api := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v0/episodes" && r.URL.Query().Get("subject_id") == "126512" {
			fmt.Fprint(w, `{"total":4,"data":[
				{"id":1,"ep":7,"sort":7},{"id":2,"ep":7,"sort":7},
				{"id":487582,"ep":8,"sort":8},{"id":487583,"ep":9,"sort":9}
			]}`)
			return
		}
		f.ServeHTTP(w, r)
	}))
	defer api.Close()
	old, pace := bgmSvc, bangumi.Pace
	bgmOnce = sync.Once{}
	bangumi.Pace = time.Millisecond
	defer func() { bgmOnce, bgmSvc, bangumi.Pace = sync.Once{}, old, pace }()
	pc := newTestPC(t, "Alice", 1)
	pc.run(func(a *AppAPI) {
		if err := a.store.Update(func(s *store.State) { s.Servers = append(s.Servers, srv) }); err != nil {
			t.Fatal(err)
		}
		a.bgm().cl.API = api.URL
		if err := writeJSONFile(a.bgmDir()+"/account.json", bgmAccount{Token: "tok", User: "ann"}); err != nil {
			t.Fatal(err)
		}
		play := func(id string) {
			a.bgmWatched(mpv.PlayRequest{ServerID: srv.ID, ReportItemID: id})
			soon(t, "Bangumi playback", func() bool { return a.bgm().idle() })
		}
		play("five")
		if len(f.log) != 0 {
			t.Errorf("series-only S12E05 wrote to S01: %v", f.log)
		}
		play("ambiguous")
		play("wrong")
		if len(f.log) != 0 || len(a.bgm().collection(a.bgmDir())) != 0 {
			t.Errorf("ambiguous or conflicting episode writes: %v, local collection: %v", f.log, a.bgm().collection(a.bgmDir()))
		}
		play("ep")
		want := []string{"126512 is 3", "126512: [487582] = 2"}
		if !slices.Equal(f.log, want) {
			t.Fatalf("S12E08 writes %v, want %v", f.log, want)
		}
		f.set(func() { f.log = nil; delete(f.kind, 126512); delete(f.seen, 487582) })
		a.markElsewhere(a.outsideDirs(), srv, "show", true)
		if !slices.Equal(f.log, want) {
			t.Fatalf("series writes %v, want %v", f.log, want)
		}
	})
}
