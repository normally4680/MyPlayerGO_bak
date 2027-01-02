package scrape

import (
	"context"
	"crypto/sha1"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
)

// Sources of the user's own (自定义刮削源): a server they run or trust, named
// by its address. Two interfaces are spoken: MetaTube's, and a small one of
// ours (docs/scrape-source.md). The app names no such server.
//
// They come after the usual sources, and are asked only
//   - first, for a file named after a number ("ABC-123", see numberOf);
//   - last, for another one, when every usual source answered and none knew it;
//   - when the user picks them in 修正匹配.
//
// Everything goes to the address given and nowhere else: no redirects to
// another host, no pictures from one.

// OwnSource is one of them. ID ("x" and ten hex digits) is a match's Source.
type OwnSource struct {
	ID, Name string
	Kind     string // OwnMetaTube or OwnJSON
	URL      string // clean (CleanOwnURL)
	Token    string // sent as a Bearer token, "" = none
}

const (
	OwnMetaTube = "metatube"
	OwnJSON     = "json"

	// AllSources asks Search for the usual sources and the user's own; ""
	// is the usual ones only.
	AllSources = "all"

	ownTimeout   = 60 * time.Second // MetaTube asks many sites for one search
	ownGap       = 500 * time.Millisecond
	ownImageGap  = 100 * time.Millisecond
	ownMaxJSON   = 4 << 20
	ownMaxImage  = 16 << 20
	ownMaxFound  = 40
	ownMaxID     = 300
	ownTitleSim  = 0.9 // a film without a number: its title must be this near
	ownInterface = "myplayergo-source"
)

var (
	errOwnToken   error = i18n.Error("scrape.err.ownToken")
	errOwnUnknown error = i18n.Error("scrape.err.ownUnknown")

	reOwnID = regexp.MustCompile(`^x[0-9a-f]{10}$`)
)

// ValidOwnID says that id can be a source's of the user's own.
func ValidOwnID(id string) bool { return reOwnID.MatchString(id) }

// OwnID is the ID a new source at a clean address gets: the same on every
// PC it is added on.
func OwnID(cleanURL string) string {
	h := sha1.Sum([]byte(cleanURL))
	return "x" + hex.EncodeToString(h[:5])
}

// CleanOwnURL makes a typed address usable as a source's base; "" when it
// isn't one. A name and password in it are refused: addresses are synced.
func CleanOwnURL(s string) string {
	s = strings.TrimSpace(s)
	if s == "" {
		return ""
	}
	if !strings.Contains(s, "://") {
		s = "http://" + s
	}
	u, err := url.Parse(s)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Hostname() == "" || u.User != nil {
		return ""
	}
	u.Host = strings.ToLower(u.Host)
	u.RawQuery, u.ForceQuery, u.Fragment, u.RawFragment = "", false, "", ""
	return strings.TrimSuffix(strings.TrimRight(u.String(), "/"), "/v1")
}

/* ---------- Numbers ---------- */

var (
	reNumber = regexp.MustCompile(`(?i)^(?:fc2[-_ ]?(?:ppv)?[-_ ]?(\d{5,8})|(?:\d{3})?[a-z]{2,6}[-_]\d{3,5})`)
	// What may be stuck to a number: a part or a kind of subtitles.
	reNumberTail = regexp.MustCompile(`(?i)^(?:ch|uc|[a-d]|u|f?hd|4k)?(?:$|[^a-z0-9])`)
	reNumberSite = regexp.MustCompile(`^[^@\s]{3,40}@`)
	reNumberLead = regexp.MustCompile(`^\s*[\[【(][^\]】)]*[\]】)]\s*`)
)

// Letters before a number that name something else.
var notNumbers = toSet(`ufc wwe nba nfl thx covid apollo area vol part ep eps episode season disc disk cd dvd
	chapter ch no nr film movie video img dsc mvi mov vid pxl dji gopr gx win test sample screen rec cam clip file`)

// Numbered reports whether a file is named after an adult film's number and
// after nothing an ordinary film could be called.
func Numbered(name string) bool {
	_, sure := numberOf(name)
	return sure
}

// numberOf finds the number a file is named after: "ABC-123-C.mp4",
// "[site] abc-123 Title". sure is false when the name may as well be an
// ordinary film's ("Dune-2021", "Dune-1080", "ABC-123 (2019)", "S01E02").
func numberOf(name string) (number string, sure bool) {
	s := strings.TrimSpace(foldWidth(baseName(name)))
	for range 4 {
		s = reNumberSite.ReplaceAllString(s, "")
		if in := strings.TrimLeft(s, "[【( "); in != s && reNumber.MatchString(in) {
			s = in
			break
		}
		t := reNumberLead.ReplaceAllString(s, "")
		if t == s {
			break
		}
		s = t
	}
	found := reNumber.FindStringSubmatch(s)
	if found == nil || !reNumberTail.MatchString(s[len(found[0]):]) {
		return "", false
	}
	if found[1] != "" {
		return "FC2-" + found[1], true
	}
	m := strings.ToUpper(strings.ReplaceAll(found[0], "_", "-"))
	letters, digits, _ := strings.Cut(m, "-")
	if l := strings.ToLower(letters); notNumbers[l] || strongNoise[l] || weakNoise[l] {
		return "", false
	}
	switch n := atoi(digits); {
	case len(digits) == 4 && n >= 1900 && n <= 2099:
		return m, false // "Dune-2021"
	case n == 480 || n == 720 || n == 1080 || n == 1440 || n == 2160:
		return m, false
	}
	g := ParseName(name)
	return m, g.Year == 0 && !(g.Kind == "tv" && g.KindSure)
}

// fileNumber is numberOf for a key's file, or for its folder when the file's
// own name says nothing ("ABC-123/video.mp4").
func fileNumber(key, fileName string) (string, bool) {
	_, p, ok := strings.Cut(key, "|")
	if !ok || p == "" {
		return numberOf(fileName)
	}
	file, dirs := splitPath(p)
	g := ParseName(file)
	if n, sure := numberOf(file); n != "" && !isJunkName(baseName(file)) {
		return n, sure
	}
	if g.Junk || g.Confidence >= MinConfidence || g.Episode > 0 || len(dirs) == 0 {
		return "", false
	}
	return numberOf(dirs[0] + ".mkv")
}

// sameNumber compares numbers however they are written: "abc_00123", "ABC-123".
func sameNumber(a, b string) bool {
	na := numberKey(a)
	return na != "" && na == numberKey(b)
}

var reZeros = regexp.MustCompile(`([A-Z])0+(\d)`)

func numberKey(s string) string {
	s = strings.ToUpper(string(normTitle(s)))
	if rest, ok := strings.CutPrefix(s, "FC2"); ok {
		return "FC2" + strings.TrimPrefix(rest, "PPV")
	}
	return reZeros.ReplaceAllString(s, "$1$2")
}

// holdsNumber says that one of the titles has the number in it.
func holdsNumber(number string, titles ...string) bool {
	k := string(normTitle(number))
	return slices.ContainsFunc(titles, func(t string) bool { return strings.Contains(string(normTitle(t)), k) })
}

/* ---------- The client ---------- */

// own is one source as a provider. Its entries have text IDs; the integer
// the rest of the app knows is made of one (refID), and Meta.Ref keeps it.
type own struct {
	src OwnSource
	hc  *http.Client
	st  *Store
	lim *limiter
	img *limiter
	mem *ownMemory
	// lang of titles, for the sources that have several.
	lang string
}

// ownMemory is what is known of the entries seen since the start: their
// text IDs, and the pictures found with them.
type ownMemory struct {
	mu     sync.Mutex
	refs   map[string]string // source/id → ref
	thumbs map[string]ownThumb
}

type ownThumb struct{ source, url string }

const maxThumbs = 3000

func (m *ownMemory) remember(source string, id int, ref string) {
	if ref == "" || id == 0 {
		return
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.refs == nil {
		m.refs = map[string]string{}
	}
	m.refs[source+"/"+strconv.Itoa(id)] = ref
}

func (m *ownMemory) ref(source string, id int) string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.refs[source+"/"+strconv.Itoa(id)]
}

func (m *ownMemory) thumb(source, u string) string {
	if u == "" {
		return ""
	}
	name := urlImageName(u, "own")
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.thumbs == nil || len(m.thumbs) >= maxThumbs {
		m.thumbs = map[string]ownThumb{}
	}
	m.thumbs[name] = ownThumb{source, u}
	return OwnPoster + name
}

// OwnPoster starts the PosterURL of a candidate of the user's own source:
// the pages get the picture through the app (Thumb), never from there.
const OwnPoster = "own:"

// refID makes a positive integer of an entry's text ID, small enough for
// JavaScript's numbers.
func refID(ref string) int {
	h := sha1.Sum([]byte(ref))
	return int(binary.BigEndian.Uint64(h[:8])>>12) | 1
}

func (o *own) id() string       { return o.src.ID }
func (o *own) honorsYear() bool { return false }

// ownClient's requests follow redirects only within the server they were sent to.
func ownClient(hc *http.Client) *http.Client {
	c := &http.Client{Timeout: ownTimeout}
	if hc != nil {
		c.Transport = hc.Transport
	}
	c.CheckRedirect = func(r *http.Request, via []*http.Request) error {
		if len(via) >= 5 || !sameServer(via[0].URL, r.URL) {
			return i18n.Error("scrape.err.ownRedirect")
		}
		return nil
	}
	return c
}

// sameServer: the same host and port, or its https in place of its http.
func sameServer(from, to *url.URL) bool {
	if from.Scheme == to.Scheme {
		return strings.EqualFold(from.Host, to.Host)
	}
	return from.Scheme == "http" && to.Scheme == "https" && strings.EqualFold(from.Hostname(), to.Hostname()) &&
		(from.Port() == "" || from.Port() == "80") && (to.Port() == "" || to.Port() == "443")
}

// get reads p (with its query) below the address. The token goes only here
// and is in no error.
func (o *own) get(ctx context.Context, p string, q url.Values, out any) error {
	u := o.src.URL + p
	if len(q) > 0 {
		u += "?" + q.Encode()
	}
	for attempt := 0; ; attempt++ {
		body, code, retry, err := o.fetch(ctx, o.lim, u, ownMaxJSON)
		if err != nil {
			return err
		}
		switch {
		case code == http.StatusOK:
			if json.Unmarshal(body, out) != nil {
				return &ownStatus{o.src.Name, code}
			}
			return nil
		case code == http.StatusUnauthorized || code == http.StatusForbidden:
			return errOwnToken
		case code == http.StatusNotFound:
			return errNotFound
		case code == http.StatusTooManyRequests:
			if attempt > 0 {
				return errors.New(i18n.T("scrape.err.rateLimited", o.src.Name))
			}
			wait := 2 * time.Second
			if n, err := strconv.Atoi(retry); err == nil && n > 0 {
				wait = min(time.Duration(n)*time.Second, 10*time.Second)
			}
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-time.After(wait):
			}
			continue
		}
		return &ownStatus{o.src.Name, code}
	}
}

// ownStatus: the server answered, but not with data (200: with something else).
type ownStatus struct {
	name string
	code int
}

func (e *ownStatus) Error() string {
	if e.code == http.StatusOK {
		return i18n.T("scrape.err.badData", e.name)
	}
	return i18n.T("scrape.err.httpStatus", e.name, e.code)
}

func (o *own) fetch(ctx context.Context, lim *limiter, u string, limit int64) (body []byte, code int, retry string, err error) {
	if err := lim.wait(ctx); err != nil {
		return nil, 0, "", err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, 0, "", errors.New(i18n.T("scrape.err.badUrl", o.src.Name))
	}
	req.Header.Set("Accept", "application/json, image/*")
	req.Header.Set("User-Agent", UserAgent)
	if o.src.Token != "" {
		req.Header.Set("Authorization", "Bearer "+o.src.Token)
	}
	resp, err := o.hc.Do(req)
	if err != nil {
		return nil, 0, "", netError(ctx, o.src.Name, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, resp.StatusCode, resp.Header.Get("Retry-After"), nil
	}
	body, err = io.ReadAll(io.LimitReader(resp.Body, limit+1))
	if err != nil {
		return nil, 0, "", netError(ctx, o.src.Name, err)
	}
	if int64(len(body)) > limit {
		return nil, 0, "", errors.New(i18n.T("scrape.err.ownTooLarge", o.src.Name))
	}
	return body, resp.StatusCode, "", nil
}

// picture reads a picture of the server's; nil when it isn't one.
func (o *own) picture(ctx context.Context, u string) []byte {
	b, code, _, err := o.fetch(ctx, o.img, u, ownMaxImage)
	if err != nil || code != http.StatusOK || !strings.HasPrefix(http.DetectContentType(b), "image/") {
		return nil
	}
	return b
}

// images caches the pictures, as fetchImages does for the usual sources.
func (o *own) images(ctx context.Context, tasks []imgTask) {
	var wg sync.WaitGroup
	var mu sync.Mutex
	for _, t := range tasks {
		if t.url == "" {
			continue
		}
		wg.Add(1)
		go func() {
			defer wg.Done()
			if !o.st.hasImage(t.name) {
				b := o.picture(ctx, t.url)
				if b == nil || o.st.writeImage(t.name, b) != nil {
					return
				}
			}
			mu.Lock()
			t.set(t.name)
			mu.Unlock()
		}()
	}
	wg.Wait()
}

func (o *own) search(ctx context.Context, kind, query string, _ int) ([]*cand, error) {
	number, sure := numberOf(query)
	if !sure {
		number = ""
	}
	return o.find(ctx, kind, query, number)
}

// find searches for a title, or for a number when there is one.
func (o *own) find(ctx context.Context, kind, query, number string) ([]*cand, error) {
	var items []ownItem
	var err error
	if o.src.Kind == OwnMetaTube {
		if kind == "tv" {
			return nil, nil // it has films only
		}
		items, err = o.metaTubeSearch(ctx, firstNonEmpty(number, query))
	} else {
		items, err = o.jsonSearch(ctx, kind, query, number)
	}
	if err != nil {
		return nil, err
	}
	out := make([]*cand, 0, len(items))
	for _, it := range items {
		if it.ref == "" || len(it.ref) > ownMaxID || it.Title == "" && it.Number == "" || kind != "" && it.Kind != kind {
			continue
		}
		cd := &cand{firstFor: map[string]bool{}, number: it.Number, aliases: append([]string{it.Title, it.Number}, it.Aliases...)}
		cd.Source, cd.SourceName, cd.ID, cd.Kind = o.src.ID, o.src.Name, refID(it.ref), it.Kind
		cd.Title, cd.OriginalTitle, cd.Year, cd.Overview = it.title(), it.OriginalTitle, it.Year, plainText(it.Overview)
		cd.PosterURL = o.mem.thumb(o.src.ID, it.Poster)
		o.mem.remember(o.src.ID, cd.ID, it.ref)
		if out = append(out, cd); len(out) >= ownMaxFound {
			break
		}
	}
	return out, nil
}

func (o *own) details(ctx context.Context, kind string, id int) (Meta, error) {
	ref := o.mem.ref(o.src.ID, id)
	if ref == "" {
		if m, ok := o.st.getDetail(o.src.ID, kind, id, 0); ok {
			ref = m.Ref
		}
	}
	if ref == "" {
		return Meta{}, errNotFound
	}
	var it ownItem
	var err error
	if o.src.Kind == OwnMetaTube {
		it, err = o.metaTubeDetails(ctx, ref)
	} else {
		it, err = o.jsonDetails(ctx, kind, ref)
	}
	if err != nil {
		return Meta{}, err
	}
	if it.Title == "" && it.Number == "" {
		return Meta{}, errors.New(i18n.T("scrape.err.badData", o.src.Name))
	}
	m := Meta{Source: o.src.ID, ID: id, Ref: ref, Kind: kind, Title: it.title(), OriginalTitle: it.OriginalTitle, Year: it.Year,
		Overview: plainText(it.Overview), Tagline: it.Tagline, Genres: it.Genres[:min(len(it.Genres), 30)], Rating: math.Min(math.Max(it.Rating, 0), 10),
		RuntimeMin: max(it.Runtime, 0), Studios: it.Studios, Directors: it.Directors, OfficialRating: it.OfficialRating,
		Adult: o.src.Kind == OwnMetaTube}
	tasks := []imgTask{
		urlTask(it.Poster, "own", func(n string) { m.Poster = n }),
		urlTask(it.Backdrop, "ownb", func(n string) { m.Backdrop = n }),
		urlTask(it.Logo, "ownl", func(n string) { m.Logo = n }),
	}
	for i, p := range it.Cast[:min(len(it.Cast), maxCast)] {
		m.Cast = append(m.Cast, Person{Name: p.Name, Role: p.Role})
		if i < castPhotos {
			tasks = append(tasks, urlTask(p.Photo, "ownp", func(n string) { m.Cast[i].Profile = n }))
		}
	}
	o.images(ctx, tasks)
	if err := ctx.Err(); err != nil {
		return Meta{}, err
	}
	return m, nil
}

func (o *own) episode(ctx context.Context, id, season, episode int) (epInfo, error) {
	ref := o.mem.ref(o.src.ID, id)
	if o.src.Kind != OwnJSON || ref == "" {
		return epInfo{}, errNotFound
	}
	var e struct {
		Title    string `json:"title"`
		Overview string `json:"overview"`
		Still    string `json:"still"`
		Runtime  int    `json:"runtime"`
	}
	q := url.Values{"id": {ref}, "season": {strconv.Itoa(max(season, 0))}, "episode": {strconv.Itoa(episode)}, "lang": {o.lang}}
	if err := o.get(ctx, "/episode", q, &e); err != nil {
		return epInfo{}, err
	}
	ep := epInfo{Title: e.Title, Overview: plainText(e.Overview), RuntimeMin: max(e.Runtime, 0)}
	o.images(ctx, []imgTask{urlTask(o.pictureURL(e.Still), "owns", func(n string) { ep.Still = n })})
	return ep, nil
}

/* ---------- Our interface (docs/scrape-source.md) ---------- */

// ownItem is an entry as our interface has it; MetaTube's are turned into it.
type ownItem struct {
	ID            string   `json:"id"`
	Kind          string   `json:"kind"`
	Number        string   `json:"number"`
	Title         string   `json:"title"`
	OriginalTitle string   `json:"originalTitle"`
	Aliases       []string `json:"aliases"`
	Year          int      `json:"year"`
	Overview      string   `json:"overview"`
	Poster        string   `json:"poster"`

	Tagline        string   `json:"tagline"`
	Genres         []string `json:"genres"`
	Rating         float64  `json:"rating"`
	Runtime        int      `json:"runtime"`
	Backdrop       string   `json:"backdrop"`
	Logo           string   `json:"logo"`
	Directors      []string `json:"directors"`
	Studios        []string `json:"studios"`
	OfficialRating string   `json:"officialRating"`
	Cast           []struct {
		Name  string `json:"name"`
		Role  string `json:"role"`
		Photo string `json:"photo"`
	} `json:"cast"`

	ref string
}

// title puts the number before the title: it is what the file is known by.
func (it ownItem) title() string {
	t := strings.TrimSpace(it.Title)
	if it.Number == "" || holdsNumber(it.Number, t) {
		return t
	}
	return strings.TrimSpace(it.Number + " " + t)
}

// pictureURL resolves a picture's address below the source's; "" when it
// leads to another server.
func (o *own) pictureURL(p string) string {
	if p == "" {
		return ""
	}
	base, err := url.Parse(o.src.URL + "/")
	if err != nil {
		return ""
	}
	u, err := base.Parse(p)
	if err != nil || u.User != nil || !sameServer(base, u) {
		return ""
	}
	return u.String()
}

func (o *own) clean(it *ownItem) {
	if it.Kind != "tv" {
		it.Kind = "movie"
	}
	it.ref = it.ID
	it.Poster, it.Backdrop, it.Logo = o.pictureURL(it.Poster), o.pictureURL(it.Backdrop), o.pictureURL(it.Logo)
	for i := range it.Cast {
		it.Cast[i].Photo = o.pictureURL(it.Cast[i].Photo)
	}
}

func (o *own) jsonSearch(ctx context.Context, kind, query, number string) ([]ownItem, error) {
	q := url.Values{"q": {query}, "lang": {o.lang}}
	if number != "" {
		q.Set("number", number)
	}
	if kind != "" {
		q.Set("kind", kind)
	}
	var body struct {
		Results []ownItem `json:"results"`
	}
	if err := o.get(ctx, "/search", q, &body); err != nil {
		if errors.Is(err, errNotFound) {
			return nil, nil
		}
		return nil, err
	}
	for i := range body.Results {
		o.clean(&body.Results[i])
	}
	return body.Results, nil
}

func (o *own) jsonDetails(ctx context.Context, kind, ref string) (ownItem, error) {
	var it ownItem
	err := o.get(ctx, "/details", url.Values{"id": {ref}, "kind": {kind}, "lang": {o.lang}}, &it)
	o.clean(&it)
	return it, err
}

/* ---------- MetaTube (metatube-community, route/route.go) ---------- */

// mtMovie is its MovieSearchResult and MovieInfo in one.
type mtMovie struct {
	ID          string   `json:"id"`
	Number      string   `json:"number"`
	Title       string   `json:"title"`
	Summary     string   `json:"summary"`
	Provider    string   `json:"provider"`
	Director    string   `json:"director"`
	Actors      []string `json:"actors"`
	Maker       string   `json:"maker"`
	Label       string   `json:"label"`
	Genres      []string `json:"genres"`
	Score       float64  `json:"score"` // of 5
	Runtime     int      `json:"runtime"`
	ReleaseDate string   `json:"release_date"`
}

func (o *own) metaTubeItem(m mtMovie) ownItem {
	it := ownItem{Kind: "movie", Number: strings.TrimSpace(m.Number), Title: strings.TrimSpace(m.Title), Overview: m.Summary,
		Genres: m.Genres, Rating: m.Score * 2, Runtime: m.Runtime}
	if m.ID == "" || m.Provider == "" {
		return it
	}
	it.ref = m.Provider + ":" + m.ID
	if y := yearOf(m.ReleaseDate); y >= 1900 {
		it.Year = y
	}
	at := url.PathEscape(m.Provider) + "/" + url.PathEscape(m.ID)
	it.Poster, it.Backdrop = o.src.URL+"/v1/images/primary/"+at, o.src.URL+"/v1/images/backdrop/"+at
	if m.Director != "" {
		it.Directors = []string{m.Director}
	}
	if s := firstNonEmpty(m.Maker, m.Label); s != "" {
		it.Studios = []string{s}
	}
	for _, a := range m.Actors {
		it.Cast = append(it.Cast, struct {
			Name  string `json:"name"`
			Role  string `json:"role"`
			Photo string `json:"photo"`
		}{Name: a})
	}
	return it
}

func (o *own) metaTubeSearch(ctx context.Context, query string) ([]ownItem, error) {
	if strings.Contains(query, "://") {
		return nil, nil // it would open the address
	}
	var body struct {
		Data []mtMovie `json:"data"`
	}
	if err := o.get(ctx, "/v1/movies/search", url.Values{"q": {query}}, &body); err != nil {
		var s *ownStatus
		if errors.Is(err, errNotFound) || errors.As(err, &s) && s.code == http.StatusBadRequest {
			return nil, nil // nothing found, or no number in it
		}
		return nil, err
	}
	out := make([]ownItem, 0, len(body.Data))
	for _, m := range body.Data {
		out = append(out, o.metaTubeItem(m))
	}
	return out, nil
}

func (o *own) metaTubeDetails(ctx context.Context, ref string) (ownItem, error) {
	provider, id, ok := strings.Cut(ref, ":")
	if !ok {
		return ownItem{}, errNotFound
	}
	var body struct {
		Data mtMovie `json:"data"`
	}
	if err := o.get(ctx, "/v1/movies/"+url.PathEscape(provider)+"/"+url.PathEscape(id), nil, &body); err != nil {
		return ownItem{}, err
	}
	if body.Data.ID == "" {
		body.Data.ID, body.Data.Provider = id, provider
	}
	return o.metaTubeItem(body.Data), nil
}

/* ---------- Testing an address ---------- */

// TestOwn asks an address (clean) which interface it speaks and whether it
// takes the token. It searches for nothing. name is what the server calls
// itself, "" if it doesn't say.
func TestOwn(ctx context.Context, hc *http.Client, cleanURL, token string) (kind, name string, err error) {
	host := cleanURL
	if u, err := url.Parse(cleanURL); err == nil {
		host = u.Host
	}
	o := &own{src: OwnSource{Name: host, URL: cleanURL, Token: token}, hc: ownClient(hc)}
	var tube struct {
		Data struct {
			Movies map[string]string `json:"movie_providers"`
		} `json:"data"`
	}
	err = o.get(ctx, "/v1/providers", nil, &tube)
	if err == nil && len(tube.Data.Movies) > 0 {
		// Without a query it answers 400, once the token is right.
		var none any
		var s *ownStatus
		if err := o.get(ctx, "/v1/movies/search", nil, &none); err != nil && !(errors.As(err, &s) && s.code == http.StatusBadRequest) {
			return "", "", err
		}
		return OwnMetaTube, "MetaTube", nil
	}
	if err != nil && ctx.Err() != nil {
		return "", "", ctx.Err()
	}
	var info struct {
		API  string `json:"api"`
		Name string `json:"name"`
	}
	err = o.get(ctx, "/info", nil, &info)
	var s *ownStatus
	switch {
	case err == nil && info.API == ownInterface:
		if r := []rune(strings.TrimSpace(info.Name)); len(r) > 0 {
			name = string(r[:min(len(r), 40)])
		}
		return OwnJSON, name, nil
	case errors.Is(err, errOwnToken):
		return "", "", err
	case err == nil, errors.Is(err, errNotFound), errors.As(err, &s):
		return "", "", errOwnUnknown
	}
	return "", "", err
}

/* ---------- In the scraper ---------- */

// ownSources are the user's, in their order.
func (sc *Scraper) ownSources(c Config) []*own {
	var out []*own
	for _, s := range c.Own {
		out = append(out, sc.ownSource(c, s))
	}
	return out
}

func (sc *Scraper) ownSource(c Config, s OwnSource) *own {
	return &own{src: s, hc: sc.ownHC, st: sc.store, lim: sc.limiterOf(s.ID, ownGap), img: sc.limiterOf(s.ID+"/img", ownImageGap), mem: &sc.ownMem, lang: c.Language}
}

func (c Config) ownByID(id string) (OwnSource, bool) {
	i := slices.IndexFunc(c.Own, func(s OwnSource) bool { return s.ID == id })
	if i < 0 {
		return OwnSource{}, false
	}
	return c.Own[i], true
}

// byNumber finds the file with that number, exactly.
func (sc *Scraper) byNumber(ctx context.Context, o *own, number string) (Meta, error) {
	cs, err := o.find(ctx, "", number, number)
	if err != nil {
		return Meta{}, err
	}
	for _, c := range cs { // the server's best first
		if sameNumber(c.number, number) {
			return sc.fetch(ctx, o, c.Kind, c.ID, 0, 0)
		}
	}
	return Meta{}, ErrNoMatch
}

// lastResort looks a file up that no usual source knows: by the number it
// may have, then by its title, which must be the entry's own.
func (sc *Scraper) lastResort(ctx context.Context, o *own, g Guess, number string) (Meta, error) {
	if number != "" {
		if m, err := sc.byNumber(ctx, o, number); !errors.Is(err, ErrNoMatch) {
			return m, err
		}
	}
	kind := ""
	if g.KindSure {
		kind = g.Kind
	}
	var all []*cand
	seen := map[int]bool{}
	for _, q := range []string{g.Title, g.AltTitle} {
		if q == "" {
			continue
		}
		cs, err := o.find(ctx, kind, q, "")
		if err != nil {
			return Meta{}, err
		}
		for _, c := range cs {
			if !seen[c.ID] {
				seen[c.ID] = true
				all = append(all, c)
			}
		}
		scoreAll(g, all)
		if best, ok := pickOwn(g, all); ok {
			return sc.fetch(ctx, o, best.Kind, best.ID, g.Season, g.Episode)
		}
	}
	return Meta{}, ErrNoMatch
}

// pickOwn is pick for the user's own sources, and stricter. A server that
// asks several sites lists one film several times: those don't compete.
func pickOwn(g Guess, cs []*cand) (*cand, bool) {
	if len(cs) == 0 {
		return nil, false
	}
	top := cs[0]
	if top.sim < ownTitleSim || top.Score < minScore {
		return nil, false
	}
	sameYear := g.Year > 0 && top.Year > 0
	if sameYear && abs(g.Year-top.Year) > 1 && g.Kind != "tv" {
		return nil, false
	}
	// "Home" alone says too little.
	short := 5
	if hasCJK(g.Title + g.AltTitle) {
		short = 3
	}
	if !sameYear && max(len(normTitle(g.Title)), len(normTitle(g.AltTitle))) < short {
		return nil, false
	}
	for _, c := range cs[1:] {
		if top.Score-c.Score >= minMargin {
			break
		}
		if string(normTitle(c.Title)) != string(normTitle(top.Title)) || c.Year != top.Year && c.Year > 0 && top.Year > 0 {
			return nil, false
		}
	}
	return top, true
}

// Thumb is a found entry's picture by the name after OwnPoster, while the
// search that found it is remembered.
func (sc *Scraper) Thumb(ctx context.Context, name string) []byte {
	if !validImageName(name) {
		return nil
	}
	sc.ownMem.mu.Lock()
	t, ok := sc.ownMem.thumbs[name]
	sc.ownMem.mu.Unlock()
	if !ok {
		return nil
	}
	c := sc.config()
	s, ok := c.ownByID(t.source)
	if !ok || !strings.HasPrefix(t.url, "http") {
		return nil
	}
	o := sc.ownSource(c, s)
	if o.pictureURL(t.url) == "" {
		return nil // the source moved since
	}
	return o.picture(ctx, t.url)
}

// Remember notes the text ID of an entry of the user's own source, which a
// correction from another PC names.
func (sc *Scraper) Remember(source string, id int, ref string) error {
	if !ValidOwnID(source) {
		return nil
	}
	if ref == "" || len(ref) > ownMaxID || refID(ref) != id {
		return fmt.Errorf("%w", errNotFound)
	}
	sc.ownMem.remember(source, id, ref)
	return nil
}

// HasOwn says that a source of the user's own is there and switched on.
func (sc *Scraper) HasOwn(id string) bool {
	_, ok := sc.config().ownByID(id)
	return ok
}
