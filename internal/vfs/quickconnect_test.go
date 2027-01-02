//go:build hosttest

package vfs

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strconv"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func TestQuickConnect(t *testing.T) {
	allowed, off, gone := false, false, false
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		tok := r.Header.Get("X-Emby-Token")
		switch {
		case r.URL.Path == "/QuickConnect/Initiate" && r.Method == "POST" && !off:
			_, _ = w.Write([]byte(`{"Authenticated":false,"Secret":"s&1","Code":"123456"}`))
		case r.URL.Path == "/QuickConnect/Initiate":
			w.WriteHeader(401)
		case r.URL.Path == "/QuickConnect/Connect" && (gone || r.URL.Query().Get("secret") != "s&1"):
			w.WriteHeader(404)
		case r.URL.Path == "/QuickConnect/Connect":
			_, _ = w.Write([]byte(`{"Authenticated":` + strconv.FormatBool(allowed) + `}`))
		case r.URL.Path == "/Users/AuthenticateWithQuickConnect":
			_, _ = w.Write([]byte(`{"AccessToken":"tok-anna","User":{"Id":"anna"}}`))
		case r.URL.Path == "/Users/Me" && tok == "tok-anna":
			_, _ = w.Write([]byte(`{"Id":"anna"}`))
		case r.URL.Path == "/Users/Me":
			w.WriteHeader(400) // a key is nobody's
		case r.URL.Path == "/Users":
			_, _ = w.Write([]byte(`[{"Id":"anna"},{"Id":"boss","Policy":{"IsAdministrator":true}}]`))
		default:
			w.WriteHeader(404)
		}
	}))
	defer ts.Close()
	u, _ := url.Parse(ts.URL)
	port, _ := strconv.Atoi(u.Port())
	srv := store.MountServer{ID: "q", Protocol: "Jellyfin", Scheme: "http", Host: u.Hostname(), Port: port}
	ctx := context.Background()
	q, err := QuickConnectStart(ctx, srv)
	if err != nil || q.Code != "123456" {
		t.Fatalf("%+v %v", q, err)
	}
	if tok, err := QuickConnectCheck(ctx, srv, q.Secret); tok != "" || err != nil {
		t.Errorf("not allowed yet: %q %v", tok, err)
	}
	allowed = true
	tok, err := QuickConnectCheck(ctx, srv, q.Secret)
	if tok != "tok-anna" || err != nil {
		t.Errorf("allowed: %q %v", tok, err)
	}
	// Signed in as who allowed it, not as the first administrator.
	for pw, want := range map[string]string{"tok-anna": "anna", "an-api-key": "boss"} {
		srv.Password = pw
		if s, err := mbAuth(srv, true); err != nil || s.userID != want {
			t.Errorf("%s: %q %v", pw, s.userID, err)
		}
	}
	gone, off = true, true
	if _, err := QuickConnectCheck(ctx, srv, q.Secret); !errors.Is(err, ErrNoQuickConnect) {
		t.Errorf("gone: %v", err)
	}
	if _, err := QuickConnectStart(ctx, srv); !errors.Is(err, ErrNoQuickConnect) {
		t.Errorf("off: %v", err)
	}
}
