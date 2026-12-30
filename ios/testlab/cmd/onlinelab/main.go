// onlinelab pretends to be the services the app speaks to besides the user's
// own files, on this computer only.
//
//	ios/testlab/lab.sh start online
//
// 18666: 飞牛影视 (test / test123) over the films of the lab.
// 18667: Trakt (/trakt) and Bangumi (/bangumi, the token is "lab-token") with a week of
// anime for the calendar: the times are those of real ones, one is the show of 飞牛影视.
//
//	/source is a 自定义刮削源, its token is "lab-source".
package main

import (
	"encoding/json"
	"flag"
	"log"
	"net"
	"net/http"
)

type obj = map[string]any

func serve(addr string, h http.Handler) {
	ln, err := net.Listen("tcp", "127.0.0.1:"+addr)
	if err != nil {
		log.Fatal(err)
	}
	go func() { log.Fatal(http.Serve(ln, h)) }()
}

func sendJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func main() {
	dir := flag.String("dir", ".", "the lab's media folder")
	flag.Parse()
	serve("18666", newFeiniu(*dir))
	online := http.NewServeMux()
	online.Handle("/source/", http.StripPrefix("/source", source(*dir)))
	online.Handle("/", newWatching(*dir))
	serve("18667", online)
	log.Print("ready")
	select {}
}
