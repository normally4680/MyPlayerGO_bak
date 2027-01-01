package update

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// iosRel is a release as GitHub lists it; more is JSON put before its files.
func iosRel(tag, more string, files ...string) string {
	var assets []string
	for _, f := range files {
		assets = append(assets, fmt.Sprintf(`{"name":%q,"browser_download_url":"https://example.invalid/%s","size":7}`, f, f))
	}
	if !strings.Contains(more, "published_at") {
		more += `"published_at":"2026-12-30T00:00:00Z",`
	}
	return fmt.Sprintf(`{"tag_name":%q,"body":" notes of %s\n","html_url":"https://example.invalid/%s",%s"assets":[%s]}`, tag, tag, tag, more, strings.Join(assets, ","))
}

func ipa(v string) string { return "MyPlayerGO-" + v + "-ios-arm64-unsigned.ipa" }

func TestLatestIOS(t *testing.T) {
	setup := "MyPlayerGO-0.4.0-windows-x64-setup.exe"
	cases := []struct {
		name, want string
		list       []string
	}{
		{"the newest is for computers only", "0.3.0", []string{iosRel("v0.4.0", "", setup), iosRel("v0.3.0", "", setup, ipa("0.3.0")), iosRel("v0.2.0", "", ipa("0.2.0"))}},
		{"drafts and pre-releases", "0.3.0", []string{iosRel("v0.6.0", `"draft":true,"published_at":null,`, ipa("0.6.0")), iosRel("v0.5.0", `"prerelease":true,`, ipa("0.5.0")), iosRel("v0.3.0", "", ipa("0.3.0"))}},
		{"other releases", "0.3.0", []string{iosRel("extensions", "", "iptv.zip", ipa("9.0.0")), iosRel("v0.4.0", "", "MyPlayerGO-0.4.0-linux-arm64-unsigned.ipa", ipa("0.3.9"), ipa("0.4.0")+".sha256"), iosRel("v0.3.0", "", ipa("0.3.0"))}},
		{"an older line published later", "0.10.0", []string{iosRel("v0.9.1", "", ipa("0.9.1")), iosRel("v0.10.0", "", ipa("0.10.0"))}},
		{"none", "", []string{iosRel("v0.4.0", "", setup)}},
		{"nothing at all", "", nil},
	}
	for _, c := range cases {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			fmt.Fprint(w, "["+strings.Join(c.list, ",")+"]")
		}))
		rel, err := LatestIOS(context.Background(), ts.Client(), ts.URL)
		ts.Close()
		if c.want == "" {
			if !errors.Is(err, ErrNoRelease) {
				t.Errorf("%s: %v %v", c.name, rel, err)
			}
			continue
		}
		if err != nil {
			t.Errorf("%s: %v", c.name, err)
			continue
		}
		if rel.Version != c.want || rel.Notes != "notes of v"+c.want || rel.PageURL != "https://example.invalid/v"+c.want || rel.Asset == nil || rel.Asset.Name != ipa(c.want) || rel.Published.IsZero() {
			t.Errorf("%s: %+v", c.name, rel)
		}
	}
}

// Many versions for computers in a row: the next page is read, and no more
// than it takes.
func TestLatestIOSFurtherBack(t *testing.T) {
	var asked []string
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked = append(asked, r.URL.Query().Get("page"))
		var l []string
		for i := range iosFeedPage {
			v := fmt.Sprintf("0.%d.%d", 9-len(asked), iosFeedPage-i)
			if len(asked) == 2 && i == 3 {
				l = append(l, iosRel("v"+v, "", ipa(v)))
			} else {
				l = append(l, iosRel("v"+v, ""))
			}
		}
		fmt.Fprint(w, "["+strings.Join(l, ",")+"]")
	}))
	defer ts.Close()
	rel, err := LatestIOS(context.Background(), ts.Client(), ts.URL)
	if err != nil || rel.Version != "0.7.47" || strings.Join(asked, " ") != "1 2" {
		t.Fatalf("%+v %v, pages %v", rel, err, asked)
	}
}

func TestLatestIOSFails(t *testing.T) {
	for _, status := range []int{403, 429, 500, 200} {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			w.WriteHeader(status)
			fmt.Fprint(w, `{"message":"API rate limit exceeded"}`)
		}))
		_, err := LatestIOS(context.Background(), ts.Client(), ts.URL)
		ts.Close()
		if !errors.Is(err, ErrUnreachable) {
			t.Errorf("%d: %v", status, err)
		}
		// Nobody is there any more.
		if _, err := LatestIOS(context.Background(), http.DefaultClient, ts.URL); !errors.Is(err, ErrUnreachable) {
			t.Errorf("offline: %v", err)
		}
	}
}
