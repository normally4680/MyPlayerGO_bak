package main

import (
	"crypto/md5"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// feiniu looks like 飞牛影视 (the requests of internal/vfs/feiniu*.go; the
// shapes are those of feiniu_test.go there): the lab's films, a show with two
// seasons, pictures, places and marks kept while it runs. Signs and the token
// are checked as the real one does.
//
// /control?token=gone   the session is over: everybody has to sign in again
// /control?reset=1      nothing is watched or liked, one film is begun
// /stats                what was reported: {"record": 3, "watched": 1, …}
type feiniu struct {
	dir string

	mu     sync.Mutex
	token  string
	logins int
	items  map[string]obj
	order  []string
	files  map[string]string // media_guid -> file
	images map[string]string // picture -> file
	marks  map[string]map[string]bool
	at     map[string]int
	last   []string // played last, newest first
	stats  map[string]int
}

var folder = regexp.MustCompile(`^(.+) \(((?:19|20)\d\d)\)$`)

func newFeiniu(dir string) *feiniu {
	f := &feiniu{dir: dir, items: map[string]obj{}, files: map[string]string{}, images: map[string]string{}, stats: map[string]int{}}
	f.reset()
	all, _ := os.ReadDir(filepath.Join(dir, "电影"))
	for i, d := range all {
		m := folder.FindStringSubmatch(d.Name())
		film := video(filepath.Join(dir, "电影", d.Name()))
		if m == nil || film == "" {
			continue
		}
		id := fmt.Sprintf("film%d", i)
		it := obj{"guid": id, "type": "Movie", "title": m[1], "overview": m[1] + "的简介。（测试资料）", "release_date": m[2] + "-05-01", "vote_average": fmt.Sprintf("%.1f", 6+float64(i%35)/10),
			"duration": 90, "runtime": 2, "genres": []int{[]int{878, 18, 28}[i%3]}, "content_ratings": "PG-13", "ancestor_guid": "lib1", "create_time": 1766000000 + i,
			"media_stream": obj{"resolutions": []string{"1080p"}, "audio_type": "AC3", "color_range_type": []string{"SDR"}}}
		if m[1] == "Arrival" {
			it["title"], it["original_title"], it["imdb_id"] = "降临", "Arrival", "tt2543164"
		}
		f.add(it, film, filepath.Join(dir, "电影", d.Name()), "poster.jpg", "fanart.jpg")
	}
	show := filepath.Join(dir, "剧集", "庆余年 (2019)")
	f.add(obj{"guid": "tv1", "type": "TV", "title": "庆余年", "overview": "年轻人范闲在庆国的成长故事。（测试资料）", "first_air_date": ownBegan().Format(time.DateOnly), "last_air_date": time.Now().Format(time.DateOnly), "status": "Returning Series", "vote_average": "8.0",
		"local_number_of_seasons": 2, "local_number_of_episodes": 6, "genres": []int{18}, "ancestor_guid": "lib2", "create_time": 1766200000}, "", show, "poster.jpg", "fanart.jpg")
	for s := 1; s <= 2; s++ {
		season := fmt.Sprintf("season%d", s)
		f.add(obj{"guid": season, "type": "Season", "title": fmt.Sprintf("第 %d 季", s), "tv_title": "庆余年", "parent_guid": "tv1", "season_number": s, "local_number_of_episodes": 3}, "", show, fmt.Sprintf("season%02d-poster.jpg", s), "")
		eps, _ := filepath.Glob(filepath.Join(show, fmt.Sprintf("Season %d", s), "*.mkv"))
		for e, file := range eps {
			f.add(obj{"guid": fmt.Sprintf("ep%d%d", s, e+1), "type": "Episode", "title": fmt.Sprintf("第 %d 集", e+1), "tv_title": "庆余年", "parent_guid": season, "parent_title": fmt.Sprintf("第 %d 季", s), "season_number": s, "episode_number": e + 1,
				"overview": "（测试资料）", "air_date": fmt.Sprintf("20%d-11-%02d", 14+5*s, 25+e+1), "duration": 150, "runtime": 3, "file_name": filepath.Base(file), "ancestor_guid": "lib2",
				"media_stream": obj{"resolutions": []string{"1080p"}, "audio_type": "AAC", "color_range_type": []string{"SDR"}}}, file, show, "fanart.jpg", "")
		}
	}
	return f
}

func video(dir string) string {
	all, _ := os.ReadDir(dir)
	for _, e := range all {
		if x := strings.ToLower(filepath.Ext(e.Name())); x == ".mkv" || x == ".mp4" || x == ".m2ts" {
			return filepath.Join(dir, e.Name())
		}
	}
	return ""
}

func (f *feiniu) reset() {
	f.marks = map[string]map[string]bool{"watched": {}, "favorite": {}}
	f.at, f.last = map[string]int{"film2": 30}, []string{"film2", "ep11"}
}

func (f *feiniu) add(it obj, file, dir, poster, back string) {
	id := it["guid"].(string)
	picture := func(name string) string {
		p := filepath.Join(dir, name)
		if _, err := os.Stat(p); name == "" || err != nil {
			return ""
		}
		at := "/" + id + "/" + name
		f.images[at] = p
		return at
	}
	it["poster"] = picture(poster)
	it["posters"], it["backdrops"] = it["poster"], picture(back)
	if file != "" {
		f.files["m-"+id] = file
		it["file_name"] = filepath.Base(file)
	}
	f.items[id] = it
	f.order = append(f.order, id)
}

// item is one with its marks; mu held.
func (f *feiniu) item(id string) obj {
	it := obj{}
	for k, v := range f.items[id] {
		it[k] = v
	}
	n := map[bool]int{true: 1}
	it["watched"], it["is_watched"], it["is_favorite"], it["ts"] = n[f.marks["watched"][id]], n[f.marks["watched"][id]], n[f.marks["favorite"][id]], f.at[id]
	return it
}

func (f *feiniu) pick(keep func(obj) bool) []obj {
	out := []obj{}
	for _, id := range f.order {
		if it := f.item(id); keep(it) {
			out = append(out, it)
		}
	}
	return out
}

func sum(s string) string { h := md5.Sum([]byte(s)); return hex.EncodeToString(h[:]) }

func signed(r *http.Request, body []byte) bool {
	v, _ := url.ParseQuery(r.Header.Get("Authx"))
	payload := string(body)
	if r.Method == http.MethodGet {
		ps := []string{}
		for k := range r.URL.Query() {
			ps = append(ps, k+"="+r.URL.Query().Get(k))
		}
		slices.Sort(ps)
		payload = strings.Join(ps, "&")
	}
	return v.Get("sign") == sum("NDzZTVxnRKP8Z0jXg1VAMonaG8akvh_"+r.URL.Path+"_"+v.Get("nonce")+"_"+v.Get("timestamp")+"_"+sum(payload)+"_16CCEB3D-AB42-077D-36A1-F355324E4237")
}

func (f *feiniu) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	body, _ := io.ReadAll(r.Body)
	answer := func(code int, msg string, data any) { sendJSON(w, 200, obj{"code": code, "msg": msg, "data": data}) }
	f.mu.Lock()
	defer f.mu.Unlock()
	switch r.URL.Path {
	case "/control":
		if r.URL.Query().Get("token") != "" {
			f.token = "gone"
		}
		if r.URL.Query().Get("reset") != "" {
			f.reset()
		}
		return
	case "/stats":
		sendJSON(w, 200, f.stats)
		f.stats = map[string]int{}
		return
	}
	p, ok := strings.CutPrefix(r.URL.Path, "/v/api/v1")
	if !ok {
		w.Header().Set("Content-Type", "text/html")
		_, _ = io.WriteString(w, "<!doctype html><title>fnOS</title>")
		return
	}
	raw := strings.HasPrefix(p, "/sys/img/") || strings.HasPrefix(p, "/media/range/")
	if !raw && !signed(r, body) {
		answer(5000, "invalid sign", nil)
		return
	}
	var in obj
	_ = json.Unmarshal(body, &in)
	str := func(k string) string { s, _ := in[k].(string); return s }
	num := func(k string) int { n, _ := in[k].(float64); return int(n) }
	switch p {
	case "/sys/config":
		answer(0, "", obj{"nas_oauth": obj{}})
		return
	case "/login":
		if str("username") != "test" || str("password") != "test123" {
			answer(-15, "username or password error", nil)
			return
		}
		f.logins++
		f.token = fmt.Sprintf("tok-%d-%d", f.logins, time.Now().UnixNano())
		answer(0, "", obj{"token": f.token})
		return
	}
	if r.Header.Get("Authorization") != f.token || f.token == "" {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	seg := strings.Split(strings.Trim(p, "/"), "/")
	last := seg[len(seg)-1]
	q := r.URL.Query()
	switch {
	case p == "/user/info":
		answer(0, "", obj{"guid": "u1", "username": "test", "is_admin": 1})
	case p == "/mediadb/list":
		answer(0, "", []obj{{"guid": "lib1", "title": "电影", "category": "Movie", "posters": []any{f.items["film2"]["poster"]}}, {"guid": "lib2", "title": "剧集", "category": "TV", "posters": []any{f.items["tv1"]["poster"]}},
			{"guid": "live", "title": "直播", "category": "IPTV", "posters": []string{}}})
	case p == "/mediadb/sum":
		n := len(f.pick(func(it obj) bool { return it["type"] == "Movie" }))
		answer(0, "", obj{"total": n + 1, "movie": n, "tv": 1})
	case p == "/play/list":
		out := []obj{}
		for _, id := range f.last {
			if f.items[id] != nil {
				out = append(out, f.item(id))
			}
		}
		answer(0, "", out)
	case p == "/item/list", p == "/favorite/list":
		tags, _ := in["tags"].(obj)
		types, _ := tags["type"].([]any)
		out := f.pick(func(it obj) bool {
			g, _ := it["genres"].([]int)
			want, _ := tags["genres"].(float64)
			return slices.Contains(types, it["type"]) && (in["ancestor_guid"] == nil || it["ancestor_guid"] == in["ancestor_guid"]) && in["parent_guid"] == nil &&
				(p != "/favorite/list" || it["is_favorite"] == 1) && (tags["watched"] == nil || tags["watched"] == strconv.Itoa(it["watched"].(int))) && (want == 0 || slices.Contains(g, int(want)))
		})
		key := func(it obj) string {
			switch str("sort_column") {
			case "sort_title":
				return fmt.Sprint(it["title"])
			case "release_date":
				return fmt.Sprint(it["release_date"], it["first_air_date"])
			case "vote_average":
				return fmt.Sprint(it["vote_average"])
			}
			return fmt.Sprint(it["create_time"])
		}
		sort.SliceStable(out, func(i, j int) bool {
			if str("sort_type") == "ASC" {
				return key(out[i]) < key(out[j])
			}
			return key(out[i]) > key(out[j])
		})
		total, size := len(out), max(num("page_size"), 1)
		from := min(max(num("page")-1, 0)*size, total)
		answer(0, "", obj{"total": total, "list": out[from:min(total, from+size)]})
	case p == "/search/list":
		answer(0, "", f.pick(func(it obj) bool {
			return (it["type"] == "Movie" || it["type"] == "TV") && strings.Contains(strings.ToLower(fmt.Sprint(it["title"], it["original_title"])), strings.ToLower(q.Get("q")))
		}))
	case p == "/tag/list":
		answer(0, "", obj{"genres": []int{878, 18, 28}})
	case p == "/tag/genres":
		answer(0, "", []obj{{"id": 878, "value": "科幻"}, {"id": 18, "value": "剧情"}, {"id": 28, "value": "动作"}})
	case p == "/item/watched", p == "/item/favorite":
		id := str("item_guid")
		on := r.Method != http.MethodDelete
		f.stats[last]++
		for k, it := range f.items {
			if k == id || last == "watched" && (it["parent_guid"] == id || f.items[fmt.Sprint(it["parent_guid"])]["parent_guid"] == id) {
				f.marks[last][k] = on
				if last == "watched" {
					delete(f.at, k)
				}
			}
		}
		answer(0, "", true)
	case strings.HasPrefix(p, "/item/"):
		if f.items[last] == nil {
			answer(-6, "no record", nil)
			return
		}
		answer(0, "", f.item(last))
	case strings.HasPrefix(p, "/season/list/"), strings.HasPrefix(p, "/episode/list/"):
		answer(0, "", f.pick(func(it obj) bool { return it["parent_guid"] == last }))
	case strings.HasPrefix(p, "/person/list/"):
		answer(0, "", obj{"total": 2, "list": []obj{{"person_guid": "p1", "name": "吴京", "role": "主角", "job": "Actor", "order": 0}, {"person_guid": "p2", "name": "郭帆", "job": "Director", "order": 0}}})
	case p == "/person/item/list":
		out := f.pick(func(it obj) bool { return it["type"] == "Movie" })
		answer(0, "", obj{"total": min(len(out), 4), "list": out[:min(len(out), 4)]})
	case strings.HasPrefix(p, "/person/"):
		answer(0, "", obj{"guid": last, "name": map[string]string{"p1": "吴京", "p2": "郭帆"}[last], "biography": "（测试资料）"})
	case p == "/play/info":
		id := str("item_guid")
		if id == "tv1" {
			id = "ep11"
		}
		if f.items[id] == nil {
			answer(-6, "no record", nil)
			return
		}
		skip := obj{}
		if f.items[id]["type"] == "Episode" {
			skip = obj{"skip_opening": 20, "skip_ending": 15}
		}
		answer(0, "", obj{"guid": id, "type": f.items[id]["type"], "parent_guid": f.items[id]["parent_guid"], "media_guid": "m-" + id, "video_guid": "v", "audio_guid": "a", "subtitle_guid": "", "ts": f.at[id], "item": f.item(id), "play_config": skip})
	case strings.HasPrefix(p, "/stream/list/"):
		m := "m-" + last
		file := f.files[m]
		size := int64(0)
		if fi, err := os.Stat(file); err == nil {
			size = fi.Size()
		}
		subs := []obj{}
		if g, _ := filepath.Glob(strings.TrimSuffix(file, filepath.Ext(file)) + "*.srt"); len(g) > 0 {
			subs = append(subs, obj{"media_guid": m, "guid": "sub-" + last, "is_external": 1, "format": "srt", "title": "简体", "language": "chi"})
		}
		answer(0, "", obj{"files": []obj{{"guid": m, "path": "/vol1/" + filepath.Base(file), "file_name": filepath.Base(file), "size": size, "can_play": 1}},
			"video_streams": []obj{{"media_guid": m, "guid": "v", "codec_name": "h264", "width": 1920, "height": 1080, "color_range_type": "SDR", "avg_frame_rate": "24000/1001", "duration": f.items[last]["duration"]}},
			"audio_streams": []obj{{"media_guid": m, "guid": "a", "codec_name": "ac3", "channels": 6, "language": "chi", "is_default": 1, "index": 1}}, "subtitle_streams": subs})
	case p == "/play/record":
		id := str("item_guid")
		f.stats["record"]++
		f.at[id] = num("ts")
		f.last = append([]string{id}, slices.DeleteFunc(f.last, func(s string) bool { return s == id })...)
		answer(0, "", nil)
	case strings.HasPrefix(p, "/subtitle/dl/"):
		file := f.files["m-"+strings.TrimPrefix(last, "sub-")]
		g, _ := filepath.Glob(strings.TrimSuffix(file, filepath.Ext(file)) + "*.srt")
		if len(g) == 0 {
			http.NotFound(w, r)
			return
		}
		http.ServeFile(w, r, g[0])
	case strings.HasPrefix(p, "/sys/img/"):
		if file := f.images[strings.TrimPrefix(p, "/sys/img")]; file != "" {
			http.ServeFile(w, r, file)
			return
		}
		http.NotFound(w, r)
	case strings.HasPrefix(p, "/media/range/"):
		file := f.files[last]
		if file == "" {
			http.NotFound(w, r)
			return
		}
		f.stats["reads"]++
		f.mu.Unlock() // a film takes its time
		http.ServeFile(w, r, file)
		f.mu.Lock()
	default:
		http.NotFound(w, r)
	}
}
