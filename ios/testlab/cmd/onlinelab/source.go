package main

import (
	"fmt"
	"net/http"
	"path/filepath"
)

// source is a 自定义刮削源 with the interface of docs/scrape-source.md and the
// token "lab-source". It knows one film under every name, rated as one for
// adults (its picture is a poster of the lab): for 模糊成人海报.
func source(dir string) http.Handler {
	posters, _ := filepath.Glob(filepath.Join(dir, "电影", "*", "poster.jpg"))
	film := obj{"id": "lab", "kind": "movie", "title": "实验室的影片", "year": 2020, "poster": "poster.jpg",
		"overview": "只有实验室的刮削源知道这部影片。", "genres": []string{"剧情"}, "rating": 7.4, "runtime": 95, "officialRating": "XXX"}
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer lab-source" {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		switch r.URL.Path {
		case "/info":
			sendJSON(w, 200, obj{"api": "myplayergo-source", "version": 1, "name": "实验室资料库"})
		case "/search":
			sendJSON(w, 200, obj{"results": []obj{film}})
		case "/details":
			sendJSON(w, 200, film)
		case "/poster.jpg":
			if len(posters) == 0 {
				http.NotFound(w, r)
				return
			}
			http.ServeFile(w, r, posters[0])
		default:
			sendJSON(w, 404, obj{"error": fmt.Sprint("no ", r.URL.Path)})
		}
	})
}
