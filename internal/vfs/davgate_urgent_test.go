package vfs

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// The folder the user opens doesn't wait behind those the app reads by
// itself, and these still keep to the limits.
func TestOpenDirGoesFirst(t *testing.T) {
	const answer = 150 * time.Millisecond
	var mu sync.Mutex
	live, most := 0, 0
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		live++
		most = max(most, live)
		mu.Unlock()
		time.Sleep(answer)
		mu.Lock()
		live--
		mu.Unlock()
		w.WriteHeader(http.StatusMultiStatus)
		_, _ = w.Write([]byte(`<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"></d:multistatus>`))
	}))
	defer ts.Close()
	u, _ := url.Parse(ts.URL)
	port, _ := strconv.Atoi(u.Port())
	srv := NormalizeServer(store.MountServer{ID: "d", Name: "d", Protocol: "WebDAV", Scheme: "http", Host: u.Hostname(), Port: port, ReqRate: 20, ReqParallel: 2})
	var wg sync.WaitGroup
	for range 12 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			_, _ = ListDir(srv, "", "/background")
		}()
	}
	time.Sleep(60 * time.Millisecond)
	start := time.Now()
	if _, err := OpenDir(srv, "", "/mine"); err != nil {
		t.Fatal(err)
	}
	took := time.Since(start)
	t.Logf("opened after %v", took)
	if took > 3*answer {
		t.Errorf("the user's folder took %v", took)
	}
	wg.Wait()
	if most > 3 {
		t.Errorf("%d requests at once", most)
	}
}
