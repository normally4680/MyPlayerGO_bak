package bangumi

import (
	"context"
	"errors"
	"fmt"
	"html"
	"maps"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Air is when a subject is broadcast, as bangumi-data has it.
type Air struct {
	Begin time.Time // of the subject
	First time.Time // the broadcast the rule counts from
	Every int       // days between two, or one of the below
	End   time.Time // the last one; zero while it goes on, or nobody knows
}

const (
	NoRule  = 0 // only the begin is known
	Once    = -1
	Monthly = -2
)

// airRow is the subject, begin, first broadcast, rule and end: times in
// minutes since 1970, 0 for none.
type airRow [5]int64

func (r airRow) air() Air {
	at := func(m int64) time.Time {
		if m == 0 {
			return time.Time{}
		}
		return time.Unix(m*60, 0).UTC()
	}
	return Air{Begin: at(r[1]), First: at(r[2]), Every: int(r[3]), End: at(r[4])}
}

// airKept is how long the times of what has ended are of use: Bangumi's
// calendar still lists some of it.
const airKept = 400 * 24 * time.Hour

var reBroadcast = regexp.MustCompile(`^R\d*/([^/]+)/P(\d+)([DWM])$`)

// airOf reads bangumi-data's times ("R/2026-10-07T15:00:00.000Z/P7D"); false
// when they say nothing of today.
func airOf(subject int, begin, broadcast, end string, now time.Time) (airRow, bool) {
	at := func(s string) int64 {
		t, err := time.Parse(time.RFC3339, s)
		if err != nil {
			return 0
		}
		return t.Unix() / 60
	}
	r := airRow{int64(subject), at(begin), 0, NoRule, at(end)}
	if r[1] == 0 || r[4] > 0 && r[4] < now.Add(-airKept).Unix()/60 {
		return r, false
	}
	if m := reBroadcast.FindStringSubmatch(broadcast); m != nil && at(m[1]) > 0 {
		n, _ := strconv.ParseInt(m[2], 10, 32)
		switch {
		case n == 0:
			n = Once
		case m[3] == "W":
			n *= 7
		case m[3] == "M":
			n = Monthly
		}
		r[2], r[3] = at(m[1]), n
	}
	return r, true
}

// From is the first broadcast at or after t and which one it is, from 1 on;
// false if there is none any more. Only with a rule.
func (a Air) From(t time.Time) (at time.Time, n int, ok bool) {
	switch {
	case a.Every == NoRule || a.First.IsZero():
		return time.Time{}, 0, false
	case !t.After(a.First):
		return a.First, 1, true
	case a.Every == Once:
		return time.Time{}, 0, false
	case a.Every == Monthly:
		for n = 1; n < 1200; n++ {
			if at = a.First.AddDate(0, n, 0); !at.Before(t) {
				return at, n + 1, true
			}
		}
		return time.Time{}, 0, false
	}
	d := time.Duration(a.Every) * 24 * time.Hour
	k := (t.Sub(a.First) + d - 1) / d
	return a.First.Add(k * d), int(k) + 1, true
}

// Counted reports whether From's number is the episode's: the rule of a show
// that moved to another time begins with some later one.
func (a Air) Counted() bool { return a.Every != NoRule && a.First.Equal(a.Begin) }

// Total is how many broadcasts there are once the end is known, else 0.
func (a Air) Total() int {
	if a.Every <= 0 || a.End.Before(a.First) || !a.Counted() {
		return 0
	}
	d := time.Duration(a.Every) * 24 * time.Hour
	if a.End.Sub(a.First)%d != 0 {
		return 0
	}
	return int(a.End.Sub(a.First)/d) + 1
}

// Show is one of the week's broadcasts.
type Show struct {
	ID      int     `json:"id"`
	Name    string  `json:"name"`
	NameCN  string  `json:"nameCn,omitempty"`
	Date    string  `json:"date,omitempty"` // the first one's, in Japan
	Weekday int     `json:"weekday"`        // 1 (Monday) to 7, in Japan
	Score   float64 `json:"score,omitempty"`
	Doing   int     `json:"doing,omitempty"`
	Eps     int     `json:"eps,omitempty"`
	Cover   string  `json:"cover,omitempty"`
	Region  Region  `json:"region,omitempty"`
}

// Calendar is what airs in a week (每日放送), with one request.
func (c *Client) Calendar(ctx context.Context) ([]Show, error) {
	var days []struct {
		Items []struct {
			ID      int    `json:"id"`
			Name    string `json:"name"`
			NameCN  string `json:"name_cn"`
			Date    string `json:"air_date"`
			Weekday int    `json:"air_weekday"`
			Eps     int    `json:"eps"`
			Rating  struct {
				Score float64 `json:"score"`
			} `json:"rating"`
			Images struct {
				Large  string `json:"large"`
				Common string `json:"common"`
			} `json:"images"`
			Collection struct {
				Doing int `json:"doing"`
			} `json:"collection"`
		} `json:"items"`
	}
	if err := c.do(ctx, http.MethodGet, "/calendar", "", nil, &days); err != nil {
		return nil, err
	}
	var out []Show
	had := map[int]bool{}
	for _, d := range days {
		for _, i := range d.Items {
			if i.ID <= 0 || had[i.ID] || i.Weekday < 1 || i.Weekday > 7 {
				continue
			}
			had[i.ID] = true
			s := Show{ID: i.ID, Name: plain(i.Name), NameCN: plain(i.NameCN), Date: i.Date, Weekday: i.Weekday, Score: i.Rating.Score, Doing: i.Collection.Doing, Eps: i.Eps, Cover: i.Images.Large}
			if s.Cover == "" {
				s.Cover = i.Images.Common
			}
			out = append(out, s)
		}
	}
	if len(out) == 0 {
		return nil, errors.New("bangumi: an empty calendar")
	}
	return out, nil
}

// SeasonShow is what the calendar doesn't tell of a show: how many episodes it
// has (0 while Bangumi doesn't know) and where it was made ("" likewise).
type SeasonShow struct {
	Eps    int
	Region Region
}

// Season tells that of the anime that began from one day on and before
// another. Bangumi's search answers in a quarter of the time its lists take.
func (c *Client) Season(ctx context.Context, from, before string) (map[int]SeasonShow, error) {
	const size, most, atOnce = 20, 25, 4 // the size is Bangumi's
	out := map[int]SeasonShow{}
	page := func(off int) (map[int]SeasonShow, int, error) {
		var got struct {
			Data []struct {
				ID   int      `json:"id"`
				Name string   `json:"name"`
				Eps  int      `json:"eps"`
				Meta []string `json:"meta_tags"`
				Tags []struct {
					Name string `json:"name"`
				} `json:"tags"`
			} `json:"data"`
			Total int `json:"total"`
		}
		ask := map[string]any{"keyword": "", "sort": "heat", "filter": map[string]any{"type": []int{2}, "air_date": []string{">=" + from, "<" + before}}}
		err := c.do(ctx, http.MethodPost, fmt.Sprintf("/v0/search/subjects?limit=%d&offset=%d", size, off), "", ask, &got)
		m := make(map[int]SeasonShow, len(got.Data))
		for _, s := range got.Data {
			var tags []string
			for _, t := range s.Tags {
				tags = append(tags, t.Name)
			}
			m[s.ID] = SeasonShow{Eps: s.Eps, Region: regionOf(s.Name, s.Meta, tags)}
		}
		return m, got.Total, err
	}
	first, total, err := page(0)
	if err != nil {
		return out, err
	}
	maps.Copy(out, first)
	var wg sync.WaitGroup
	var mu sync.Mutex
	slots := make(chan struct{}, atOnce)
	for n := 1; n < most && n*size < total; n++ {
		wg.Go(func() {
			slots <- struct{}{}
			defer func() { <-slots }()
			m, _, e := page(n * size)
			mu.Lock()
			defer mu.Unlock()
			maps.Copy(out, m)
			if e != nil {
				err = e
			}
		})
	}
	wg.Wait()
	return out, err
}

// plain undoes the escaping of the older answers ("&amp;").
func plain(s string) string { return strings.TrimSpace(html.UnescapeString(s)) }
