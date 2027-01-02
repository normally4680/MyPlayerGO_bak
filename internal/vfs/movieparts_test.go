package vfs

import (
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestEmbyMovieParts(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("/Users", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, `[{"Id":"user"}]`)
	})
	mux.HandleFunc("/Users/user/Items/movie", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, `{"Id":"movie","Type":"Movie","PartCount":3,"Name":"Example","Path":"film-CD1.strm","MediaSources":[{"Id":"one"},{"Id":"alternative"}]}`)
	})
	mux.HandleFunc("/Users/user/Items/b", func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprint(w, `{"Id":"b","Type":"Video","ExtraType":"AdditionalPart","ParentId":"movie","PartCount":1}`)
	})
	mux.HandleFunc("/Videos/movie/AdditionalParts", func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Query().Get("UserId") != "user" || r.Header.Get("X-Emby-Token") != "test-key" {
			t.Error("missing session")
		}
		fmt.Fprint(w, `{"Items":[{"Id":"movie","Type":"Movie"},
			{"Id":"b","Type":"Video","Path":"film-CD2.strm","MediaSources":[{"Id":"two"}]},
			{"Id":"b","Type":"Video"},{"Id":"a","Type":"Video","Path":"film-CD3.strm","MediaSources":[{"Id":"three"}]}]}`)
	})
	s := httptest.NewServer(mux)
	defer s.Close()
	srv := serverFor("Emby", s.URL)
	srv.Password = "test-key"
	for _, start := range []string{"movie", "b"} {
		item, err := MediaServerItem(srv, "", start)
		if err != nil {
			t.Fatal(err)
		}
		parts, err := EmbyMovieParts(srv, "", item)
		if err != nil || len(parts) != 3 {
			t.Fatalf("from %s: got %d parts, %v", start, len(parts), err)
		}
		for i, id := range []string{"movie", "b", "a"} {
			m := parts[i].Media
			video, source := mbStreamIDs(m.StreamURL)
			if video != id || m.RemoteID != id || source != []string{"one", "two", "three"}[i] {
				t.Fatalf("CD%d: wrong stream or version", i+1)
			}
			if strm, _ := strmSources.Load(srv.ID + "\x00" + video + "\x00" + source); strm != true {
				t.Errorf("CD%d not registered as STRM", i+1)
			}
		}
	}
	one, err := MediaServerItem(srv, "", "movie")
	if err != nil {
		t.Fatal(err)
	}
	one.PartCount = 1
	if p, err := EmbyMovieParts(srv, "", one); err != nil || len(p) != 0 {
		t.Fatal("versions treated as discs")
	}
	one.PartCount = 4
	if _, err := EmbyMovieParts(srv, "", one); err == nil {
		t.Fatal("incomplete stack accepted")
	}
}
