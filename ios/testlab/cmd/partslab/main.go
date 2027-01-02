// partslab stands before the lab's Emby and makes a film in two parts of two
// of its films: 千与千寻 goes on with 降临. Everything else is Emby's own answer.
// What the app reports of playing ends here, so the server's places stay.
//
//	ios/testlab/lab.sh start parts
//
// 18198: Emby, test / test123. /control?mode=ok|broken|slow is how the parts
// are answered; /stats has the reports since it was asked last.
package main

import (
	"bytes"
	"encoding/json"
	"io"
	"log"
	"net/http"
	"net/http/httputil"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const first, second = "千与千寻", "降临"

type obj = map[string]any

var (
	upstream = &url.URL{Scheme: "http", Host: "127.0.0.1:18196"}
	itemPath = regexp.MustCompile(`(?i)^(?:/emby)?/Users/([^/]+)/Items/([^/?]+)$`)
	morePath = regexp.MustCompile(`(?i)^(?:/emby)?/Videos/([^/]+)/AdditionalParts$`)
	mu       sync.Mutex
	mode     = "ok"
	reports  []obj
	ids      = map[string]string{} // the films' names and their IDs
)

// ask gets a page of Emby with the headers of r.
func ask(r *http.Request, path string, q url.Values, v any) error {
	u := *upstream
	u.Path, u.RawQuery = path, q.Encode()
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, u.String(), nil)
	if err != nil {
		return err
	}
	for _, h := range []string{"X-Emby-Token", "X-Emby-Authorization", "Authorization"} {
		if x := r.Header.Get(h); x != "" {
			req.Header.Set(h, x)
		}
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	return json.NewDecoder(resp.Body).Decode(v)
}

func idOf(r *http.Request, user, name string) string {
	mu.Lock()
	id := ids[name]
	mu.Unlock()
	if id != "" {
		return id
	}
	var l struct{ Items []struct{ Id, Name string } }
	if ask(r, "/Users/"+user+"/Items", url.Values{"Recursive": {"true"}, "IncludeItemTypes": {"Movie"}, "SearchTerm": {name}}, &l) != nil {
		return ""
	}
	for _, i := range l.Items {
		if i.Name == name {
			mu.Lock()
			ids[name] = i.Id
			mu.Unlock()
			return i.Id
		}
	}
	return ""
}

func send(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(v)
}

func main() {
	proxy := httputil.NewSingleHostReverseProxy(upstream)
	proxy.ModifyResponse = func(resp *http.Response) error {
		m := itemPath.FindStringSubmatch(resp.Request.URL.Path)
		if m == nil || resp.StatusCode != http.StatusOK {
			return nil
		}
		b, err := io.ReadAll(resp.Body)
		if err != nil {
			return err
		}
		resp.Body.Close()
		var it obj
		if json.Unmarshal(b, &it) == nil {
			switch it["Name"] {
			case first:
				it["PartCount"] = 2
			case second:
				it["Type"], it["ExtraType"], it["ParentId"] = "Video", "AdditionalPart", idOf(resp.Request, m[1], first)
			}
			b, _ = json.Marshal(it)
		}
		resp.Body = io.NopCloser(bytes.NewReader(b))
		resp.ContentLength = int64(len(b))
		resp.Header.Set("Content-Length", strconv.Itoa(len(b)))
		return nil
	}
	log.Fatal(http.ListenAndServe("127.0.0.1:18198", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.URL.Path == "/control":
			mu.Lock()
			mode = r.URL.Query().Get("mode")
			mu.Unlock()
			return
		case r.URL.Path == "/stats":
			mu.Lock()
			defer mu.Unlock()
			send(w, append([]obj{}, reports...))
			reports = nil
			return
		case r.Method == http.MethodPost && strings.Contains(r.URL.Path, "/Sessions/Playing"):
			var v obj
			_ = json.NewDecoder(r.Body).Decode(&v)
			mu.Lock()
			reports = append(reports, obj{"what": r.URL.Path[strings.LastIndex(r.URL.Path, "/")+1:], "item": v["ItemId"], "ticks": v["PositionTicks"]})
			mu.Unlock()
			w.WriteHeader(http.StatusNoContent)
			return
		}
		m := morePath.FindStringSubmatch(r.URL.Path)
		if m == nil {
			r.Host = upstream.Host
			r.Header.Del("Accept-Encoding") // to be read here
			proxy.ServeHTTP(w, r)
			return
		}
		mu.Lock()
		now := mode
		mu.Unlock()
		switch now {
		case "broken":
			http.Error(w, "no parts today", http.StatusInternalServerError)
			return
		case "slow":
			time.Sleep(8 * time.Second)
		}
		user, l := r.URL.Query().Get("UserId"), []obj{}
		if m[1] == idOf(r, user, first) {
			var it obj
			if ask(r, "/Users/"+user+"/Items/"+idOf(r, user, second), url.Values{"Fields": {"Path,MediaSources"}}, &it) == nil {
				it["Type"], it["ExtraType"], it["ParentId"], it["Name"] = "Video", "AdditionalPart", m[1], first+" - cd2"
				l = append(l, it)
			}
		}
		send(w, obj{"Items": l, "TotalRecordCount": len(l)})
	})))
}
