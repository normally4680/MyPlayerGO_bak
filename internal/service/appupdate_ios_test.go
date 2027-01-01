package service

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

// The newest release is for computers only: iOS has the one before it.
func TestHostUpdateLook(t *testing.T) {
	status := 200
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(status)
		_, _ = w.Write([]byte(`[{"tag_name":"v0.9.0","published_at":"2026-12-30T00:00:00Z","assets":[{"name":"MyPlayerGO-0.9.0-macos-arm64.dmg"}]},
			{"tag_name":"v0.8.0","body":"notes","html_url":"https://example.invalid/v0.8.0","published_at":"2026-12-29T00:00:00Z","assets":[{"name":"MyPlayerGO-0.8.0-ios-arm64-unsigned.ipa"}]}]`))
	}))
	defer ts.Close()
	t.Setenv("MPG_UPDATE_FEED", ts.URL)
	a := &AppAPI{}
	for current, want := range map[string]string{"0.7.9": "0.8.0", "0.8.0": "", "0.8.1": "", "0.10.0": ""} {
		if u, err := a.HostUpdateLook(current); err != nil || u.Version != want {
			t.Errorf("%s: %+v %v", current, u, err)
		}
	}
	if u, _ := a.HostUpdateLook("0.7.9"); u.Notes != "notes" || u.PageURL != "https://example.invalid/v0.8.0" || u.Published == 0 {
		t.Errorf("%+v", u)
	}
	status = 403
	if u, err := a.HostUpdateLook("0.7.9"); err == nil {
		t.Errorf("asked too often: %+v", u)
	}
}
