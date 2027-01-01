package service

import (
	"context"
	"errors"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/update"
)

// HostUpdate is a newer version of the iOS app; without a Version there is
// none.
type HostUpdate struct {
	Version string `json:"version"`
	Notes   string `json:"notes"`
	PageURL string `json:"pageUrl"`
	// Published in milliseconds.
	Published int64 `json:"published"`
}

// HostUpdateLook looks for a published version of the iOS app newer than
// current (检查更新). It only says so: whoever wants it signs and installs it.
func (a *AppAPI) HostUpdateLook(current string) (HostUpdate, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	rel, err := update.LatestIOS(ctx, extHTTPClient(), update.IOSFeed())
	switch {
	case errors.Is(err, update.ErrNoRelease):
		return HostUpdate{}, nil
	case err != nil:
		return HostUpdate{}, err
	case !update.Newer(rel.Version, current):
		return HostUpdate{}, nil
	}
	return HostUpdate{Version: rel.Version, Notes: rel.Notes, PageURL: rel.PageURL, Published: rel.Published.UnixMilli()}, nil
}
