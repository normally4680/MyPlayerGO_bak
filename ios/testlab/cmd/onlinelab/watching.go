package main

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/bangumi"
)

// watching looks like Trakt and Bangumi to internal/trakt and
// internal/bangumi: signing in, and what they are told is written down.
//
// /control?confirm=0   a code isn't confirmed by itself after 6 s
// /control?reset=1     nobody is signed in, nothing was told
// /told                what was told since the last time, as a list
type watching struct {
	mu      sync.Mutex
	confirm bool
	begun   time.Time
	token   string
	n       int
	told    []string
	seen    map[int]bool // Bangumi's episodes, subject*1000+n
	kind    map[int]int
	shows   []airing
	posters []string
}

func newWatching(dir string) *watching {
	l := &watching{confirm: true, told: []string{}, seen: map[int]bool{}, kind: map[int]int{ownShow: 3}}
	l.posters, _ = filepath.Glob(filepath.Join(dir, "电影", "*", "poster.jpg"))
	l.posters = append(l.posters, filepath.Join(dir, "剧集", "庆余年 (2019)", "poster.jpg"))
	tb := (&bangumi.Tables{}).Get()
	now := time.Now()
	for id := 900000; id > 0 && len(l.shows) < 40; id-- {
		if a, ok := tb.Air(id); ok && a.End.IsZero() && a.Counted() && a.Begin.Before(now) && now.Sub(a.Begin) < 85*24*time.Hour {
			l.shows = append(l.shows, airing{id, a.Begin})
		}
	}
	return l
}

// ownShow is 庆余年, whose episodes the look-alike of 飞牛影视 has; the third
// is on today.
const ownShow = 900001

// ownBegan is the day of its first episode.
func ownBegan() time.Time { return time.Now().AddDate(0, 0, -14) }

type airing struct {
	id    int
	begin time.Time
}

func (l *watching) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	raw, _ := io.ReadAll(r.Body)
	var in obj
	_ = json.Unmarshal(raw, &in)
	l.mu.Lock()
	defer l.mu.Unlock()
	switch r.URL.Path {
	case "/control":
		q := r.URL.Query()
		if v := q.Get("confirm"); v != "" {
			l.confirm = v != "0"
		}
		if q.Get("reset") != "" {
			l.token, l.told, l.seen, l.kind = "", []string{}, map[int]bool{}, map[int]int{ownShow: 3}
		}
		return
	case "/told":
		sendJSON(w, 200, l.told)
		l.told = []string{}
		return
	}
	if p, ok := strings.CutPrefix(r.URL.Path, "/pictures/r/400/pic/cover/"); ok {
		n := 0
		_, _ = fmt.Sscan(strings.TrimSuffix(p, ".jpg"), &n)
		if n == ownShow {
			n = len(l.posters) - 1
		}
		http.ServeFile(w, r, l.posters[n%len(l.posters)])
		return
	}
	if p, ok := strings.CutPrefix(r.URL.Path, "/trakt"); ok {
		l.trakt(w, r, p, in)
	} else if p, ok := strings.CutPrefix(r.URL.Path, "/bangumi"); ok {
		l.bangumi(w, r, p, in)
	} else {
		http.NotFound(w, r)
	}
}

func (l *watching) trakt(w http.ResponseWriter, r *http.Request, p string, in obj) {
	grant := func() {
		l.n++
		l.token = fmt.Sprintf("access-%d-%d", l.n, time.Now().Unix())
		sendJSON(w, 200, obj{"access_token": l.token, "refresh_token": "refresh-" + l.token, "expires_in": 604800})
	}
	switch p {
	case "/activate/LAB12345":
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = io.WriteString(w, `<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1"><body style="font:17px -apple-system;margin:32px 24px"><h2>Trakt</h2><p>LAB12345</p></body>`)
		return
	case "/oauth/device/code":
		l.begun = time.Now()
		sendJSON(w, 200, obj{"device_code": "dev", "user_code": "LAB12345", "verification_url": "http://" + r.Host + "/trakt/activate", "expires_in": 600, "interval": 1})
		return
	case "/oauth/device/token":
		if !l.confirm || time.Since(l.begun) < 6*time.Second {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		grant()
		return
	case "/oauth/token":
		if in["refresh_token"] != "refresh-"+l.token {
			sendJSON(w, 400, obj{"error": "invalid_grant"})
			return
		}
		grant()
		return
	case "/oauth/revoke":
		l.told = append(l.told, "trakt revoke")
		l.token = ""
		return
	}
	if l.token == "" || r.Header.Get("Authorization") != "Bearer "+l.token {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	switch p {
	case "/users/settings":
		sendJSON(w, 200, obj{"user": obj{"username": "labwatcher"}})
	case "/sync/last_activities":
		sendJSON(w, 200, obj{"movies": obj{"watched_at": "a"}, "episodes": obj{"watched_at": "a"}})
	case "/sync/history/movies", "/sync/history/episodes":
		w.Header().Set("X-Pagination-Page-Count", "1")
		sendJSON(w, 200, []any{})
	default:
		b, _ := json.Marshal(in)
		l.told = append(l.told, "trakt "+p+" "+string(b))
		sendJSON(w, 201, obj{})
	}
}

func (l *watching) bangumi(w http.ResponseWriter, r *http.Request, p string, in obj) {
	const eps = 12
	seg := strings.Split(strings.Trim(p, "/"), "/")
	signed := r.Header.Get("Authorization") == "Bearer lab-token"
	if !signed && (r.Header.Get("Authorization") != "" || p == "/v0/me") {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	episodes := func(subject int, own bool) {
		all := []any{}
		for i := 1; i <= eps; i++ {
			e := obj{"id": subject*1000 + i, "ep": i, "sort": i, "name": fmt.Sprintf("Episode %d", i), "name_cn": fmt.Sprintf("第 %d 话的名字", i), "desc": "这一话的简介。（测试资料）", "duration_seconds": 1440}
			if subject == ownShow {
				e["airdate"] = time.Now().AddDate(0, 0, 7*(i-3)).Format(time.DateOnly)
			}
			if own {
				e = obj{"episode": e, "type": map[bool]int{true: 2}[l.seen[subject*1000+i]]}
			}
			all = append(all, e)
		}
		sendJSON(w, 200, obj{"data": all, "total": eps})
	}
	var subject int
	switch {
	case p == "/calendar":
		days := make([]obj, 7)
		put := func(id int, begin time.Time, name string, doing int) {
			d := (int(begin.In(time.FixedZone("JST", 9*3600)).Weekday()) + 6) % 7
			items, _ := days[d]["items"].([]obj)
			days[d] = obj{"items": append(items, obj{"id": id, "name": name + " original", "name_cn": name, "air_date": begin.Format(time.DateOnly), "air_weekday": d + 1, "eps": 24,
				"rating": obj{"score": 6 + float64(id%30)/10}, "collection": obj{"doing": doing}, "images": obj{"large": fmt.Sprintf("https://lain.bgm.tv/pic/cover/%d.jpg", id)}})}
		}
		for i, s := range l.shows {
			put(s.id, s.begin, fmt.Sprintf("放送动画 %d", i+1), 100*(i%17))
		}
		put(ownShow, ownBegan(), "庆余年", 5000)
		for i, d := range days {
			if d == nil {
				days[i] = obj{"items": []obj{}}
			}
		}
		sendJSON(w, 200, days)
	case p == "/v0/search/subjects":
		sendJSON(w, 200, obj{"data": []any{}, "total": 0})
	case len(seg) == 3 && seg[1] == "subjects":
		_, _ = fmt.Sscan(seg[2], &subject)
		sendJSON(w, 200, obj{"id": subject, "type": 2, "name": "original", "name_cn": "实验番剧", "summary": "一部只在实验室里播出的动画。（测试资料）", "date": ownBegan().Format(time.DateOnly), "platform": "TV", "eps": eps,
			"images": obj{"large": fmt.Sprintf("https://lain.bgm.tv/pic/cover/%d.jpg", subject)}, "rating": obj{"score": 7.7, "total": 100}, "meta_tags": []string{"奇幻", "冒险"}})
	case len(seg) == 4 && seg[1] == "subjects" && seg[3] == "characters":
		sendJSON(w, 200, []obj{{"name": "范闲", "relation": "主角", "images": obj{}, "actors": []obj{{"name": "张若昀", "images": obj{}}}}, {"name": "林婉儿", "relation": "主角", "images": obj{}, "actors": []obj{{"name": "李沁", "images": obj{}}}}})
	case p == "/v0/me":
		sendJSON(w, 200, obj{"username": "labwatcher", "nickname": "实验观众"})
	case p == "/v0/episodes":
		_, _ = fmt.Sscan(r.URL.Query().Get("subject_id"), &subject)
		episodes(subject, false)
	case len(seg) == 4 && seg[3] == "collections":
		out := []any{}
		for s, k := range l.kind {
			if fmt.Sprint(k) == r.URL.Query().Get("type") {
				out = append(out, obj{"subject_id": s, "type": k, "ep_status": 0})
			}
		}
		sendJSON(w, 200, obj{"data": out, "total": len(out)})
	case len(seg) == 6 && seg[5] == "episodes":
		_, _ = fmt.Sscan(seg[4], &subject)
		if r.Method == http.MethodGet {
			episodes(subject, true)
			return
		}
		b, _ := json.Marshal(in)
		l.told = append(l.told, fmt.Sprintf("bangumi %d %s", subject, b))
		ids, _ := in["episode_id"].([]any)
		for _, id := range ids {
			n, _ := id.(float64)
			l.seen[int(n)] = in["type"] == 2.0
		}
		w.WriteHeader(http.StatusNoContent)
	case len(seg) == 5 && seg[3] == "collections":
		_, _ = fmt.Sscan(seg[4], &subject)
		if r.Method == http.MethodPost {
			k, _ := in["type"].(float64)
			l.kind[subject] = int(k)
			l.told = append(l.told, fmt.Sprintf("bangumi %d is %d", subject, int(k)))
			w.WriteHeader(http.StatusNoContent)
			return
		}
		if l.kind[subject] == 0 {
			http.NotFound(w, r)
			return
		}
		sendJSON(w, 200, obj{"subject_id": subject, "type": l.kind[subject]})
	default:
		http.NotFound(w, r)
	}
}
