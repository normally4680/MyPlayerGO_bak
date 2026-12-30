package clouddrive

import (
	"context"
	"encoding/json"
	"fmt"
	"maps"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// Set is the drives signed in to on this device. The sign-ins are in a file
// of their own: they are no part of the app's state, of an exported
// configuration or of the account sync.
type Set struct {
	path string

	mu      sync.Mutex
	secrets map[string]Secret // by host
	open    map[string]*face
}

// Open reads the sign-ins kept in dir.
func Open(dir string) *Set {
	s := &Set{path: filepath.Join(dir, "signins.json"), secrets: map[string]Secret{}, open: map[string]*face{}}
	if b, err := os.ReadFile(s.path); err == nil {
		_ = json.Unmarshal(b, &s.secrets)
	}
	return s
}

func (s *Set) saveLocked() error {
	if err := os.MkdirAll(filepath.Dir(s.path), 0o700); err != nil {
		return err
	}
	b, err := json.Marshal(s.secrets)
	if err != nil {
		return err
	}
	tmp := s.path + ".new"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

// face is the drive at host, drives.ErrSignIn when it isn't signed in to.
func (s *Set) face(host string) (*face, error) {
	host = strings.ToLower(host)
	k, ok := kinds[drives.KindOf(host)]
	if !ok {
		return nil, fmt.Errorf("%w here", drives.ErrNoProgram)
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if f := s.open[host]; f != nil {
		return f, nil
	}
	secret := s.secrets[host]
	if len(secret) == 0 {
		return nil, drives.ErrSignIn
	}
	f := &face{prefix: drives.DavPath(host)}
	f.drive = k.open(maps.Clone(secret), func(now Secret) { s.renewed(host, f, now) })
	s.open[host] = f
	return f, nil
}

// renewed keeps what a drive changed of its sign-in.
func (s *Set) renewed(host string, by *face, now Secret) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.open[host] != by || maps.Equal(s.secrets[host], now) {
		return // signed in anew, or removed, meanwhile
	}
	s.secrets[host] = maps.Clone(now)
	_ = s.saveLocked()
}

// SignIn keeps secret for the drive at host, once the drive has taken it.
func (s *Set) SignIn(ctx context.Context, host string, secret Secret) error {
	host = strings.ToLower(host)
	k, ok := kinds[drives.KindOf(host)]
	if !ok {
		return fmt.Errorf("%w here", drives.ErrNoProgram)
	}
	latest := maps.Clone(secret)
	var mu sync.Mutex
	d := k.open(maps.Clone(secret), func(now Secret) { mu.Lock(); latest = maps.Clone(now); mu.Unlock() })
	if err := d.Check(ctx); err != nil {
		return err
	}
	mu.Lock()
	defer mu.Unlock()
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.open, host)
	s.secrets[host] = latest
	return s.saveLocked()
}

// Remove forgets the drive at host.
func (s *Set) Remove(host string) {
	host = strings.ToLower(host)
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.open, host)
	if _, ok := s.secrets[host]; ok {
		delete(s.secrets, host)
		_ = s.saveLocked()
	}
}

// Keep drops the sign-ins of all hosts but those in used.
func (s *Set) Keep(used map[string]bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	n := len(s.secrets)
	maps.DeleteFunc(s.secrets, func(h string, _ Secret) bool { return !used[h] })
	if len(s.secrets) != n {
		_ = s.saveLocked()
	}
}

// RoundTrip answers a request to a drive's address.
func (s *Set) RoundTrip(r *http.Request) (*http.Response, error) {
	f, err := s.face(r.URL.Hostname())
	if err != nil {
		if r.Body != nil {
			r.Body.Close()
		}
		return nil, err
	}
	return f.RoundTrip(r)
}

// SignInByCode lets the drive's own app sign in: show is told the code to
// scan, a new one when it ran out, until ctx ends.
func SignInByCode(ctx context.Context, kind string, show func(Code)) (Secret, error) {
	k, ok := kinds[kind]
	if !ok || k.signIn == nil {
		return nil, fmt.Errorf("no code to scan for %q", kind)
	}
	return k.signIn(ctx, show)
}

// SignInPage is the drive's own sign-in page for a phone.
func SignInPage(ctx context.Context, kind string) (Page, error) {
	if k := kinds[kind]; k.page != nil {
		return k.page(ctx)
	}
	return Page{}, fmt.Errorf("no page for %q", kind)
}

// HasCode says the drive's own app can sign in by a code.
func HasCode(kind string) bool { return kinds[kind].signIn != nil }

// SignInByTicket ends a sign-in on that page with what it posted.
func SignInByTicket(ctx context.Context, kind, ticket string) (Secret, error) {
	k := kinds[kind]
	if k.ticket == nil {
		return nil, fmt.Errorf("no page for %q", kind)
	}
	return k.ticket(ctx, ticket)
}

func pause(ctx context.Context, d time.Duration) error {
	t := time.NewTimer(d)
	defer t.Stop()
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-t.C:
		return nil
	}
}
