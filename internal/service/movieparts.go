package service

import (
	"fmt"
	"slices"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/trakt"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// movieResume is the part to go on with (from 1). The server keeps each part's
// place for every device, as for any other film. It can't for a part whose
// runtime it doesn't know (a STRM file): there this PC's history tells.
func movieResume(parts []vfs.MSItem, history []store.HistoryEntry, remember bool) int {
	for i := range parts {
		p := &parts[i]
		if p.RuntimeSec > 0 {
			continue
		}
		if h := partHistory(history, p.ServerID, p.ID); h.DurationSec > 0 {
			p.RuntimeSec = int(h.DurationSec)
			if !p.Played {
				p.PositionSec, p.Played = int(h.PositionSec), h.Finished()
			}
		}
	}
	if !remember {
		return 1
	}
	// The part left half way, the later one of two; else the first not seen.
	for i, p := range slices.Backward(parts) {
		if !p.Played && p.PositionSec > 0 {
			return i + 1
		}
	}
	for i, p := range parts {
		if !p.Played {
			return i + 1
		}
	}
	return 1
}

// wholeMovies are items found to have no further parts, with the time: a film
// opened from its page isn't asked about again when it plays.
var wholeMovies sync.Map

const (
	wholeMovieFor = 10 * time.Minute
	partsWait     = 4 * time.Second // the film starts without an answer then
)

// withParts turns req into the part to play, with the list of all of them.
func (a *AppAPI) withParts(req mpv.PlayRequest, list []PlaylistItem) (mpv.PlayRequest, []PlaylistItem) {
	if req.Episode || req.ReportItemID == "" || req.BlurayMenu || req.Live || a.gateway == nil {
		return req, list
	}
	srv, ok := a.serverByID(req.ServerID)
	if !ok || srv.Protocol != "Emby" {
		return req, list
	}
	if at, ok := wholeMovies.Load(srv.ID + "|" + req.ReportItemID); ok && time.Since(at.(time.Time)) < wholeMovieFor {
		return req, list
	}
	type answer struct {
		item vfs.MSItem
		err  error
	}
	got := make(chan answer, 1)
	go func() {
		item, err := a.MSItem(srv.ID, req.ReportItemID)
		got <- answer{item, err}
	}()
	select {
	case r := <-got:
		if r.item.PartsUnavailable || r.err != nil && req.MoviePartID != "" {
			req.MoreParts = true // do not mark a partially loaded movie watched
		} else if len(r.item.Parts) > 1 {
			return a.prepareMovie(req, r.item)
		}
	case <-time.After(partsWait):
		req.MoreParts = req.MoviePartID != ""
	}
	return req, list
}

// prepareMovie runs before resolving a STRM address. Every disc needs its
// own server item ID, stream, subtitles, history key and playback reports.
func (a *AppAPI) prepareMovie(req mpv.PlayRequest, item vfs.MSItem) (mpv.PlayRequest, []PlaylistItem) {
	root := item.Parts[0]
	at := item.ResumePart - 1
	if req.MoviePartID != "" || item.ID != root.ID {
		id := req.MoviePartID
		if id == "" {
			id = item.ID
		}
		at = slices.IndexFunc(item.Parts, func(p vfs.MSItem) bool { return p.ID == id })
	} else if req.FromStart {
		at = 0
	}
	if at < 0 || at >= len(item.Parts) {
		at = 0
	}
	st := a.store.Snapshot()
	list := make([]PlaylistItem, len(item.Parts))
	var pending []string
	for i, part := range item.Parts {
		m := part.Media
		label := fmt.Sprintf("CD%d", i+1)
		it := PlaylistItem{Title: label, Sub: root.Name, PlayTitle: root.Name + " " + label,
			MovieID: root.ID, MoreParts: i+1 < len(list), ServerID: root.ServerID, RemoteID: part.ID,
			Path: m.StreamURL, MediaID: m.ID, HasBlurayMenu: m.HasBlurayMenu,
			LogoURL: root.LogoURL, ThumbURL: root.ThumbURL, Duration: float64(part.RuntimeSec), Watched: part.Played}
		if !part.Played && it.Duration > 0 {
			it.Progress = float64(part.PositionSec) / it.Duration
		}
		if it.MoreParts && (!part.Played || partHistory(st.History, root.ServerID, part.ID).PartSkipped) {
			pending = append(pending, part.ID)
		}
		list[i] = it
	}
	list[len(list)-1].PendingParts = pending
	chosen := list[at]
	if chosen.RemoteID != req.ReportItemID {
		req.Path, req.DisplayPath = chosen.Path, ""
		req.MediaID, req.ReportItemID = chosen.MediaID, chosen.RemoteID
		req.HasBlurayMenu = chosen.HasBlurayMenu
	}
	req.Title, req.LogoURL = chosen.PlayTitle, chosen.LogoURL
	req.MovieID, req.MoreParts = chosen.MovieID, chosen.MoreParts
	req.PendingParts = chosen.PendingParts
	req.StartSec = 0
	if !req.FromStart && !chosen.Watched && st.Settings.RememberProgress {
		req.StartSec = float64(item.Parts[at].PositionSec)
	}
	return req, list
}

func partHistory(history []store.HistoryEntry, server, id string) store.HistoryEntry {
	for _, h := range history {
		if h.ServerID == server && h.RemoteID == id {
			return h
		}
	}
	return store.HistoryEntry{}
}

// Only external reports use the parent. Emby and history keep the disc ID.
func movieRequest(req mpv.PlayRequest) mpv.PlayRequest {
	if req.MovieID != "" {
		req.ReportItemID = req.MovieID
	}
	return req
}

// Count played media seconds per disc. A seek to the end should not
// complete the whole movie. Resuming near the credits needs less time.
type partWatch struct {
	account                    string
	start, pos, seconds, speed float64
	at                         time.Time
}

func (w *partWatch) observe(pos, speed float64, skip bool, now time.Time) {
	if w.at.IsZero() {
		w.start = pos
	} else if d := pos - w.pos; !skip && d > 0 && d <= now.Sub(w.at).Seconds()*w.speed*2+2 {
		w.seconds += d
	}
	w.at, w.pos, w.speed = now, pos, max(1, speed)
}

func (w partWatch) watched(dur float64) bool {
	if dur <= 0 || w.pos*100 < dur*trakt.WatchedFrom {
		return false
	}
	target := dur * trakt.WatchedFrom / 100
	floor := min(dur*0.1, 30.0, max(5.0, (dur-w.start)*0.7))
	return w.seconds >= max(floor, (target-w.start)*0.7)
}

// Keep only the last disc's outcome for late history callbacks.
type partResult struct {
	account, server, item string
	watched               bool
}

// History may arrive before traktEnded. Project the final sample on a copy
// so saving progress never advances the real session twice.
func (p *traktService) partSkipped(req mpv.PlayRequest, pos, dur float64, account string) bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	s := p.cur
	if s != nil && s.part != nil && s.part.account == account && s.req.ServerID == req.ServerID && s.req.ReportItemID == req.ReportItemID && s.req.Path == req.Path {
		final := *s.part
		final.observe(pos, final.speed, s.paused, time.Now())
		return !final.watched(dur)
	}
	last := p.lastPart
	return last.account != account || last.server != req.ServerID || last.item != req.ReportItemID || !last.watched
}

// Jumping straight to the last disc should not scrobble the whole movie.
// Earlier parts may have finished since the playlist was assembled.
func (a *AppAPI) canScrobbleMovie(req mpv.PlayRequest) bool {
	if req.MoreParts {
		return false
	}
	if len(req.PendingParts) == 0 {
		return true
	}
	history := a.store.Snapshot().History
	for _, id := range req.PendingParts {
		h := partHistory(history, req.ServerID, id)
		if h.PartSkipped || h.DurationSec <= 0 || h.PositionSec*100 < h.DurationSec*trakt.WatchedFrom {
			return false
		}
	}
	return true
}
