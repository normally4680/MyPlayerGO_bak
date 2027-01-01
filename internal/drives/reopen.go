package drives

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"regexp"
	"slices"
	"strings"
	"time"
	"unicode/utf8"
)

// OpenList opens a drive once, as it starts. When that fails (no network yet,
// a sign-in the drive wants confirmed), some drivers keep nothing to work
// with, and every request fails with a bare 500 until OpenList starts again.
// Such a drive is opened once more here, not too often: some sign in with the
// password each time, and a drive that is asked again and again locks the
// account.

// opensEachStart are drivers that keep no sign-in between two starts: they
// use the password again. OpenList isn't ended for want of work while one of
// them is connected.
var opensEachStart = []string{"Thunder", "ThunderX", "ThunderBrowser"}

// reopenWaits is how long after a failed try the next one may come.
var reopenWaits = []time.Duration{time.Minute, 5 * time.Minute, 15 * time.Minute, 30 * time.Minute}

type reopening struct {
	tries int
	next  time.Time
	err   error
}

// notOpen says err is a drive OpenList has, but could not open.
func notOpen(err error) bool {
	var ae *apiError
	if !errors.As(err, &ae) {
		return false
	}
	msg := strings.ToLower(ae.Message)
	return strings.Contains(msg, "storage not init") || strings.Contains(msg, "empty token")
}

// offline are the words of an error on the way to a drive, not of its own.
var offline = []string{"dial tcp", "no such host", "timeout", "deadline exceeded", "connection re", "connection was", "connectex", "network is", "unreachable", "eof", "tls:", "proxyconnect"}

// reopen opens the drive at host again: nil when it is open now.
func (m *Manager) reopen(ctx context.Context, host string) error {
	m.reopenMu.Lock()
	defer m.reopenMu.Unlock()
	r := m.reopened[host]
	if time.Now().Before(r.next) {
		return r.err // nil: it was opened a moment ago
	}
	s, err := m.find(ctx, mountOf(host))
	if err != nil {
		return err
	}
	if s == nil {
		return ErrSignIn
	}
	err = m.api(ctx, http.MethodPost, "/api/admin/storage/update", s, nil)
	if ctx.Err() != nil {
		return ctx.Err()
	}
	m.forget(host)
	if err == nil {
		m.reopened[host] = reopening{next: time.Now().Add(reopenWaits[0])}
		return nil
	}
	var ae *apiError
	if errors.As(err, &ae) && !errors.Is(signInError(err), ErrSignIn) {
		msg := strings.ToLower(ae.Message)
		if !slices.ContainsFunc(offline, func(w string) bool { return strings.Contains(msg, w) }) {
			// The drive itself said no: only a new sign-in helps.
			err = fmt.Errorf("%w: %s", ErrSignIn, ae.Message)
		}
	}
	err = signInError(err)
	r.err = err
	r.next = time.Now().Add(reopenWaits[min(r.tries, len(reopenWaits)-1)])
	r.tries++
	m.reopened[host] = r
	return err
}

// refusal asks for the drive's own words when a file didn't open: WebDAV
// answers a bare 500. nil when it has none.
func (m *Manager) refusal(r *http.Request) error {
	p, ok := strings.CutPrefix(r.URL.Path, "/dav/")
	if !ok || strings.HasSuffix(p, "/") {
		return nil
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	err := m.api(ctx, http.MethodPost, "/api/fs/link", map[string]string{"path": "/" + p}, nil)
	var ae *apiError
	if !errors.As(err, &ae) {
		return nil
	}
	return signInError(err)
}

// keepsRunning says p has a drive that would have to sign in anew.
func (p *process) keepsRunning(ctx context.Context) bool {
	token, err := p.login(ctx)
	if err != nil {
		return false
	}
	var out struct {
		Content []storage `json:"content"`
	}
	if p.call(ctx, http.MethodGet, "/api/admin/storage/list?page=1&per_page=1000", token, nil, &out) != nil {
		return false
	}
	return slices.ContainsFunc(out.Content, func(s storage) bool { return !s.Disabled && slices.Contains(opensEachStart, s.Driver) })
}

var (
	wordsAround = regexp.MustCompile(`(?i)(failed (to )?(get|list|init|drop|load)( \w+)?( but storage is already created)?|storage not init|storage status): `)
	wordsURL    = regexp.MustCompile(`(?i)\b(get|post|put|head) "[^"]*": |https?://\S+`)
)

// Words are a drive's own words in err, without OpenList's around them, the
// page some drivers put in, and addresses (they may hold a sign-in).
func Words(err error) (string, bool) {
	var ae *apiError
	if !errors.As(err, &ae) {
		return "", false
	}
	s, _, _ := strings.Cut(ae.Message, "<")
	s = wordsURL.ReplaceAllString(wordsAround.ReplaceAllString(s, ""), "")
	if u, err := url.QueryUnescape(s); err == nil && utf8.ValidString(u) {
		s = u
	}
	s = strings.Join(strings.Fields(s), " ")
	if r := []rune(s); len(r) > 160 {
		s = string(r[:160]) + "…"
	}
	return s, s != ""
}
