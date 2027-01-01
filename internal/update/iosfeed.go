package update

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/buildinfo"
)

// The iOS app is one file of a release, unsigned: whoever uses it signs it.
// Not every release has it, so the newest one says nothing about iOS.

// IOSFeed is where the releases are listed, newest first: MPG_UPDATE_FEED
// (a URL answering like GitHub's, for tests), else the repository's.
func IOSFeed() string {
	if f := strings.TrimSpace(os.Getenv("MPG_UPDATE_FEED")); f != "" {
		return f
	}
	return "https://api.github.com/repos/" + buildinfo.Repo + "/releases"
}

var iosIpaName = regexp.MustCompile(`^MyPlayerGO-(\d+\.\d+\.\d+)-ios-arm64-unsigned\.ipa$`)

const (
	iosFeedPage  = 50
	iosFeedPages = 4
)

// LatestIOS is the newest published version that has the iOS app
// (MyPlayerGO-<version>-ios-arm64-unsigned.ipa): no draft, no pre-release, no
// release for computers only. ErrNoRelease: there is none.
func LatestIOS(ctx context.Context, hc *http.Client, feed string) (*Release, error) {
	for page := 1; page <= iosFeedPages; page++ {
		all, err := iosReleases(ctx, hc, feed, page)
		if err != nil {
			return nil, err
		}
		var best *Release
		for _, r := range all {
			if rel := iosRelease(r); rel != nil && (best == nil || Newer(rel.Version, best.Version)) {
				best = rel
			}
		}
		if best != nil {
			return best, nil
		}
		if len(all) < iosFeedPage {
			break
		}
	}
	return nil, ErrNoRelease
}

// iosRelease is r as a version of the iOS app, nil when it is none. The
// file has to be of the release's own version.
func iosRelease(r ghRelease) *Release {
	version := strings.TrimPrefix(r.Tag, "v")
	if r.Draft || r.Prerelease || r.Published.IsZero() {
		return nil
	}
	for _, a := range r.Assets {
		m := iosIpaName.FindStringSubmatch(a.Name)
		if m == nil || m[1] != version {
			continue
		}
		return &Release{
			Version: version, Tag: r.Tag, Notes: strings.TrimSpace(r.Body), PageURL: r.HTMLURL, Published: r.Published,
			Asset: &Asset{Name: a.Name, URL: a.URL, Size: a.Size},
		}
	}
	return nil
}

func iosReleases(ctx context.Context, hc *http.Client, feed string, page int) ([]ghRelease, error) {
	q := url.Values{"per_page": {strconv.Itoa(iosFeedPage)}, "page": {strconv.Itoa(page)}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, feed+"?"+q.Encode(), nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("X-GitHub-Api-Version", "2022-11-28")
	req.Header.Set("User-Agent", "MyPlayerGO/"+buildinfo.Version)
	resp, err := hc.Do(req)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnreachable, err)
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusNotFound:
		return nil, ErrNoRelease
	default: // 403 and 429: asked too often
		return nil, fmt.Errorf("%w: HTTP %d", ErrUnreachable, resp.StatusCode)
	}
	var all []ghRelease
	if err := json.NewDecoder(io.LimitReader(resp.Body, 16<<20)).Decode(&all); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrUnreachable, err)
	}
	return all, nil
}
