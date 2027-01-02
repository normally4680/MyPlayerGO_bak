// Package bangumi keeps a user's Bangumi (bgm.tv) collection in step: which
// subjects they watch and which episodes they have seen. It signs in with an
// access token of the user's own, since Bangumi's other way needs a secret
// that a program people install can't hold.
package bangumi

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/scrape"
)

// TokenPage is where the user makes an access token.
const TokenPage = "https://next.bgm.tv/demo/access-token"

const apiBase = "https://api.bgm.tv"

// Client is Bangumi's API.
type Client struct {
	HTTP *http.Client
	API  string // "" is Bangumi's
}

// Kinds of a collection.
const (
	Wish    = 1
	Done    = 2
	Doing   = 3
	OnHold  = 4
	Dropped = 5
)

// StatusError is an answer other than a success.
type StatusError struct{ Code int }

func (e *StatusError) Error() string { return fmt.Sprintf("bangumi: HTTP %d", e.Code) }

// Status is err's HTTP status, 0 if there was no answer.
func Status(err error) int {
	var s *StatusError
	if errors.As(err, &s) {
		return s.Code
	}
	return 0
}

// Again reports whether the same request may succeed later.
func Again(err error) bool {
	c := Status(err)
	return err != nil && (c == 0 || c == http.StatusTooManyRequests || c >= 500)
}

func (c *Client) do(ctx context.Context, method, path, token string, body, out any) error {
	base := c.API
	if base == "" {
		base = apiBase
	}
	var rd io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, base+path, rd)
	if err != nil {
		return err
	}
	req.Header.Set("User-Agent", scrape.UserAgent)
	req.Header.Set("Accept", "application/json")
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return &StatusError{resp.StatusCode}
	}
	if err != nil || out == nil {
		return err
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return fmt.Errorf("bangumi: %w", err)
	}
	return nil
}

// User is whose token it is.
type User struct {
	Username string `json:"username"` // in addresses
	Nickname string `json:"nickname"`
}

func (c *Client) Me(ctx context.Context, token string) (User, error) {
	var u User
	err := c.do(ctx, http.MethodGet, "/v0/me", token, nil, &u)
	if err == nil && u.Username == "" {
		err = errors.New("bangumi: no user in the answer")
	}
	return u, err
}

// Collection is what the user made of a subject. Kind 0: nothing.
type Collection struct {
	Subject int `json:"subject_id"`
	Kind    int `json:"type"`
	Seen    int `json:"ep_status"` // episodes
	// About is the subject itself, in the lists only.
	About struct {
		Eps int `json:"eps"`
	} `json:"subject"`
}

func (c *Client) Collection(ctx context.Context, token, user string, subject int) (Collection, error) {
	var out Collection
	err := c.do(ctx, http.MethodGet, fmt.Sprintf("/v0/users/%s/collections/%d", url.PathEscape(user), subject), token, nil, &out)
	if Status(err) == http.StatusNotFound {
		return Collection{Subject: subject}, nil
	}
	return out, err
}

// SetCollection makes a subject one the user watches, has watched…
func (c *Client) SetCollection(ctx context.Context, token string, subject, kind int) error {
	return c.do(ctx, http.MethodPost, fmt.Sprintf("/v0/users/-/collections/%d", subject), token, map[string]int{"type": kind}, nil)
}

// Collections are the user's animation and series of a kind.
func (c *Client) Collections(ctx context.Context, token, user string, kind int) ([]Collection, error) {
	var all []Collection
	for _, subject := range []int{2, 6} { // animation, live action
		for off := 0; off < 20000; {
			var page struct {
				Data  []Collection `json:"data"`
				Total int          `json:"total"`
			}
			q := url.Values{"subject_type": {strconv.Itoa(subject)}, "type": {strconv.Itoa(kind)}, "limit": {"50"}, "offset": {strconv.Itoa(off)}}
			if err := c.do(ctx, http.MethodGet, fmt.Sprintf("/v0/users/%s/collections?%s", url.PathEscape(user), q.Encode()), token, nil, &page); err != nil {
				return nil, err
			}
			all = append(all, page.Data...)
			off += len(page.Data)
			if len(page.Data) == 0 || off >= page.Total {
				break
			}
			if err := pause(ctx); err != nil {
				return nil, err
			}
		}
	}
	return all, nil
}

// Episode is one of a subject's, in its order.
type Episode struct {
	ID   int     `json:"id"`
	Type int     `json:"type,omitempty"`
	Ep   float64 `json:"ep"`   // counted in the subject
	Sort float64 `json:"sort"` // counted on from the seasons before
	Air  string  `json:"airdate"`
	Seen bool    `json:"-"`
}

// EpisodeText is one with what is said of it.
type EpisodeText struct {
	Episode
	Name    string `json:"name"`
	NameCN  string `json:"name_cn"`
	Desc    string `json:"desc"`
	Seconds int    `json:"duration_seconds"`
}

const pageOf = 100

// Episodes are a subject's proper ones; with a token, and the subject in the
// collection, Seen says which the user has watched.
func (c *Client) Episodes(ctx context.Context, token string, subject int, collected bool) ([]Episode, error) {
	all, err := c.EpisodeTexts(ctx, token, subject, collected)
	if err != nil {
		return nil, err
	}
	var out []Episode
	for _, e := range all {
		out = append(out, e.Episode)
	}
	return out, nil
}

// EpisodeTexts is Episodes with their titles and stories.
func (c *Client) EpisodeTexts(ctx context.Context, token string, subject int, collected bool) ([]EpisodeText, error) {
	var all []EpisodeText
	for off := 0; off < 5000; {
		var total, n int
		if collected {
			var page struct {
				Data []struct {
					Episode EpisodeText `json:"episode"`
					Kind    int         `json:"type"`
				} `json:"data"`
				Total int `json:"total"`
			}
			if err := c.do(ctx, http.MethodGet, fmt.Sprintf("/v0/users/-/collections/%d/episodes?episode_type=0&limit=%d&offset=%d", subject, pageOf, off), token, nil, &page); err != nil {
				return nil, err
			}
			for _, e := range page.Data {
				e.Episode.Seen = e.Kind == Done
				all = append(all, e.Episode)
			}
			total, n = page.Total, len(page.Data)
		} else {
			var page struct {
				Data  []EpisodeText `json:"data"`
				Total int           `json:"total"`
			}
			if err := c.do(ctx, http.MethodGet, fmt.Sprintf("/v0/episodes?subject_id=%d&type=0&limit=%d&offset=%d", subject, pageOf, off), token, nil, &page); err != nil {
				return nil, err
			}
			all = append(all, page.Data...)
			total, n = page.Total, len(page.Data)
		}
		off += n
		if n == 0 || off >= total {
			break
		}
		if err := pause(ctx); err != nil {
			return nil, err
		}
	}
	return all, nil
}

// SetEpisodes marks episodes of a subject in the collection as seen or not.
func (c *Client) SetEpisodes(ctx context.Context, token string, subject int, ids []int, seen bool) error {
	kind := 0
	if seen {
		kind = Done
	}
	return c.do(ctx, http.MethodPatch, fmt.Sprintf("/v0/users/-/collections/%d/episodes", subject), token,
		map[string]any{"episode_id": ids, "type": kind}, nil)
}

// Pace is the time between two requests of a row of them.
var Pace = 400 * time.Millisecond

func pause(ctx context.Context) error {
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-time.After(Pace):
		return nil
	}
}

// Find prefers an episode's local number, then its cumulative number.
func Find(eps []Episode, n int) int {
	return findNumber(eps, n, true)
}

// Nth takes a season-local number (as returned by Table.Show). Only use
// cumulative numbers if the subject has no local numbers at all.
func Nth(eps []Episode, n int) int {
	return findNumber(eps, n, false)
}

// Missing episodes and specials can leave gaps. Never infer a number from
// slice position or break a tie by choosing the first result.
func findNumber(eps []Episode, n int, loose bool) int {
	if n <= 0 {
		return -1
	}
	idx := -1
	numbered := false
	for i, e := range eps {
		if e.Type != 0 {
			continue
		}
		numbered = numbered || e.Ep > 0
		if e.Ep == float64(n) {
			if idx >= 0 {
				return -1
			}
			idx = i
		}
	}
	if idx >= 0 || (numbered && !loose) {
		return idx
	}
	for i, e := range eps {
		if e.Type == 0 && e.Sort == float64(n) {
			if idx >= 0 {
				return -1
			}
			idx = i
		}
	}
	return idx
}
