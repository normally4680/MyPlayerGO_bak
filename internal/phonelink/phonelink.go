// Package phonelink lets a phone do for a television what is tedious with a
// remote: write down a server, sign in to an account, fetch the pictures taken
// of a film. The television opens a small page in the home network and shows
// its address as a QR code. Any phone opens it in its browser; the iPhone app
// speaks the same protocol (Read, Ask).
//
// What is said is sealed (NaCl secretbox) with a key made for this once. The
// key stands behind the # of the address, which a browser never sends: who
// listens in the network sees neither it nor a password. The page itself comes
// over plain HTTP, as there is no certificate for an address at home: somebody
// who can change what passes through the network could change the page.
package phonelink

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/sha256"
	_ "embed"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"syscall"
	"time"

	"golang.org/x/crypto/nacl/secretbox"
)

// AppScheme is what the iPhone app opens: myplayergo://tv?to=…&key=…&name=….
const AppScheme = "myplayergo://tv"

// Linger is how long a phone may go on after the code has left the screen: it
// is in the middle of something.
var Linger = 10 * time.Minute

// Host is where the page listens, "" for this device's address in the home
// network; tests use 127.0.0.1.
var Host string

const (
	maxBody  = 2 << 20
	nonceLen = 24
	// shots are named by the app.
	shotName = `^[A-Za-z0-9._-]{1,80}\.jpg$`
)

var shotRe = regexp.MustCompile(shotName)

//go:embed page/setup.html
var setupPage []byte

//go:embed page/shots.html
var shotsPage []byte

//go:embed page/nacl.js
var naclJS []byte

// Handler answers one thing a phone asks for.
type Handler func(ctx context.Context, op string, in json.RawMessage) (any, error)

// Key seals what both sides say.
type Key = [32]byte

// Server is the television's side.
type Server struct {
	handle Handler
	ln     net.Listener
	srv    *http.Server
	addr   string

	mu    sync.Mutex
	key   Key
	until time.Time // zero: the code is on the screen
	open  bool
	seen  map[string]time.Time
	token string
	shots string
	// ended: it closed itself, a new one has to be opened.
	ended bool
}

// HomeAddress is this device's address in the home network.
func HomeAddress() (string, error) {
	if Host != "" {
		return Host, nil
	}
	all, err := net.Interfaces()
	if err != nil {
		return "", err
	}
	found := ""
	for _, i := range all {
		if i.Flags&net.FlagUp == 0 || i.Flags&net.FlagPointToPoint != 0 {
			continue // a tunnel is no home network
		}
		as, _ := i.Addrs()
		for _, a := range as {
			if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsPrivate() {
				if strings.HasPrefix(i.Name, "en") {
					return n.IP.String(), nil
				}
				if found == "" {
					found = n.IP.String()
				}
			}
		}
	}
	if found == "" {
		return "", errors.New("not in a home network")
	}
	return found, nil
}

// Listen opens the television's side. Nothing is answered until Setup or Shots.
func Listen(h Handler) (*Server, error) {
	host, err := HomeAddress()
	if err != nil {
		return nil, err
	}
	ln, err := net.Listen("tcp4", net.JoinHostPort(host, "0"))
	if err != nil {
		return nil, err
	}
	s := &Server{handle: h, ln: ln, addr: ln.Addr().String(), seen: map[string]time.Time{}}
	mux := http.NewServeMux()
	mux.HandleFunc("GET /{$}", s.page)
	mux.HandleFunc("GET /nacl.js", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
		_, _ = w.Write(naclJS)
	})
	mux.HandleFunc("POST /api", s.api)
	mux.HandleFunc("GET /p/{token}/{$}", s.gallery)
	mux.HandleFunc("GET /p/{token}/{name}", s.shot)
	s.srv = &http.Server{Handler: s.guard(mux), ReadHeaderTimeout: 10 * time.Second, ReadTimeout: 30 * time.Second, WriteTimeout: 3 * time.Minute, MaxHeaderBytes: 16 << 10}
	go func() { _ = s.srv.Serve(ln) }()
	return s, nil
}

// Alive tells whether it still answers: a system that put the app to sleep may
// have taken the socket away.
func (s *Server) Alive() bool {
	c, err := net.DialTimeout("tcp4", s.addr, 400*time.Millisecond)
	if err != nil {
		return false
	}
	_ = c.Close()
	host, err := HomeAddress()
	return err == nil && strings.HasPrefix(s.addr, host+":")
}

// Close ends it for everybody.
func (s *Server) Close() { _ = s.srv.Close() }

// guard refuses what wasn't asked of this address: a web page elsewhere could
// have its own name lead here.
func (s *Server) guard(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Frame-Options", "DENY")
		h.Set("Content-Security-Policy", "default-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
		if r.Host != s.addr {
			http.Error(w, "", http.StatusMisdirectedRequest)
			return
		}
		next.ServeHTTP(w, r)
	})
}

// Setup begins to answer and gives the address for the code. As long as a phone
// still may go on with the one before, that one is given again. "": it has ended.
func (s *Server) Setup() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ended {
		return ""
	}
	if !s.isOpen() {
		_, _ = rand.Read(s.key[:])
		clear(s.seen)
	}
	s.open, s.until = true, time.Time{}
	return "http://" + s.addr + "/#" + base64.RawURLEncoding.EncodeToString(s.key[:])
}

// Leave: the code has left the screen. When no phone may go on any more and there
// are no pictures to fetch, the port is closed, too.
func (s *Server) Leave() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.open && s.until.IsZero() {
		s.until = time.Now().Add(Linger)
		time.AfterFunc(Linger+50*time.Millisecond, func() {
			s.mu.Lock()
			defer s.mu.Unlock()
			if !s.isOpen() && s.token == "" {
				s.ended = true
				s.Close()
			}
		})
	}
}

func (s *Server) isOpen() bool { return s.open && (s.until.IsZero() || time.Now().Before(s.until)) }

// Shots gives the address of a page with the pictures in dir, now and as they come;
// "": it has ended.
func (s *Server) Shots(dir string) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.ended {
		return ""
	}
	if s.token == "" || s.shots != dir {
		var b [16]byte
		_, _ = rand.Read(b[:])
		s.token, s.shots = base64.RawURLEncoding.EncodeToString(b[:]), dir
	}
	return "http://" + s.addr + "/p/" + s.token + "/"
}

/* ---------- Setting up ---------- */

func (s *Server) page(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write(setupPage)
}

type request struct {
	ID string          `json:"id"`
	Op string          `json:"op"`
	In json.RawMessage `json:"in,omitempty"`
}

type answer struct {
	ID string `json:"id"`
	// Op is never set: what has one is a question somebody sent back.
	Op    string          `json:"op,omitempty"`
	Out   json.RawMessage `json:"out,omitempty"`
	Error string          `json:"error,omitempty"`
}

func (s *Server) api(w http.ResponseWriter, r *http.Request) {
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBody))
	if err != nil {
		w.WriteHeader(http.StatusRequestEntityTooLarge)
		return
	}
	s.mu.Lock()
	open, key := s.isOpen(), s.key
	s.mu.Unlock()
	if !open {
		w.WriteHeader(http.StatusGone)
		return
	}
	var q request
	raw, ok := Unseal(&key, body)
	if !ok || json.Unmarshal(raw, &q) != nil || len(q.ID) < 16 || len(q.ID) > 64 {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	s.mu.Lock()
	_, again := s.seen[q.ID]
	s.seen[q.ID] = time.Now()
	if len(s.seen) > 2000 { // far more than anybody presses
		s.open = false
	}
	s.mu.Unlock()
	if again { // recorded and sent a second time
		w.WriteHeader(http.StatusConflict)
		return
	}
	a := answer{ID: q.ID}
	if out, err := s.handle(r.Context(), q.Op, q.In); err != nil {
		a.Error = err.Error()
	} else if a.Out, err = json.Marshal(out); err != nil {
		a.Error = err.Error()
	}
	b, _ := json.Marshal(a)
	w.Header().Set("Content-Type", "application/octet-stream")
	_, _ = w.Write(Seal(&key, b))
}

// Seal puts b into a box only the key opens.
func Seal(key *Key, b []byte) []byte {
	var n [nonceLen]byte
	_, _ = rand.Read(n[:])
	return secretbox.Seal(n[:], b, &n, key)
}

// Unseal opens it again.
func Unseal(key *Key, b []byte) ([]byte, bool) {
	if len(b) < nonceLen+secretbox.Overhead {
		return nil, false
	}
	var n [nonceLen]byte
	copy(n[:], b)
	return secretbox.Open(nil, b[nonceLen:], &n, key)
}

/* ---------- Pictures ---------- */

func (s *Server) dirFor(r *http.Request) (string, bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.shots, s.token != "" && r.PathValue("token") == s.token
}

func (s *Server) gallery(w http.ResponseWriter, r *http.Request) {
	if _, ok := s.dirFor(r); !ok {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write(shotsPage)
}

func (s *Server) shot(w http.ResponseWriter, r *http.Request) {
	dir, ok := s.dirFor(r)
	name := r.PathValue("name")
	if !ok {
		http.NotFound(w, r)
		return
	}
	if name == "list" {
		out := []string{}
		all, _ := os.ReadDir(dir)
		for _, e := range all {
			if shotRe.MatchString(e.Name()) && !e.IsDir() {
				out = append(out, e.Name())
			}
		}
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(out)
		return
	}
	if !shotRe.MatchString(name) {
		http.NotFound(w, r)
		return
	}
	f, err := os.Open(filepath.Join(dir, name))
	if err != nil {
		http.NotFound(w, r)
		return
	}
	defer f.Close()
	// A picture never changes; the phone asks for it again when it is saved.
	w.Header().Set("Cache-Control", "private, max-age=86400")
	w.Header().Set("Content-Type", "image/jpeg")
	if r.URL.Query().Has("save") {
		w.Header().Set("Content-Disposition", `attachment; filename="MyPlayerGO-`+name+`"`)
	}
	http.ServeContent(w, r, "", time.Time{}, f)
}

/* ---------- The phone's side, for the app ---------- */

// Television is one whose code the phone has read.
type Television struct {
	Name string
	to   string
	key  Key
}

// AppLink is the code's address for the app, from the one for a browser.
func AppLink(address, name string) string {
	u, err := url.Parse(address)
	if err != nil {
		return ""
	}
	return AppScheme + "?" + url.Values{"to": {u.Host}, "key": {u.Fragment}, "name": {name}}.Encode()
}

// Read reads a code, as the camera or the page gives it. It has to lead to a
// device in the home network: a code can be put up by anybody.
func Read(code string) (*Television, error) {
	u, err := url.Parse(strings.TrimSpace(code))
	if err != nil {
		return nil, err
	}
	to, key, name := u.Host, u.Fragment, ""
	if strings.HasPrefix(code, AppScheme+"?") {
		q := u.Query()
		to, key, name = q.Get("to"), q.Get("key"), q.Get("name")
	} else if u.Scheme != "http" {
		return nil, errors.New("not a television's code")
	}
	host, port, err := net.SplitHostPort(to)
	ip := net.ParseIP(host)
	if err != nil || port == "" || ip == nil || !(ip.IsPrivate() || ip.IsLoopback() && Host != "") {
		return nil, errors.New("not in a home network")
	}
	raw, err := base64.RawURLEncoding.DecodeString(key)
	if err != nil || len(raw) != 32 {
		return nil, errors.New("not a television's code")
	}
	t := &Television{Name: name, to: to}
	copy(t.key[:], raw)
	return t, nil
}

// Check is a short number made from the key. Both sides show it: a link can be
// put up by anybody and carry any name, the number only the real one has.
func (t *Television) Check() string { return checkOf(t.key) }

func checkOf(k Key) string {
	h := sha256.Sum256(append([]byte("myplayergo phone check\n"), k[:]...))
	return fmt.Sprintf("%04d", binary.BigEndian.Uint32(h[:4])%10000)
}

// Check is the number of the code that is on the screen.
func (s *Server) Check() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return checkOf(s.key)
}

// ErrGone: the code isn't on the television any more.
var ErrGone = errors.New("the code isn't on the television any more")

// ErrSilent: there is no answer, or none of the television's.
var ErrSilent = errors.New("the television gave no answer")

// wsaRefused is Windows' number for a refused connection, where
// syscall.ECONNREFUSED is one of Go's own.
const wsaRefused = syscall.Errno(10061)

// Ask has the television do something; out may be nil.
// Errors: ErrGone, ErrSilent, else what the television says.
func (t *Television) Ask(ctx context.Context, op string, in, out any) error {
	var id [18]byte
	_, _ = rand.Read(id[:])
	q := request{ID: base64.RawURLEncoding.EncodeToString(id[:]), Op: op}
	var err error
	if in != nil {
		if q.In, err = json.Marshal(in); err != nil {
			return err
		}
	}
	b, _ := json.Marshal(q)
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, "http://"+t.to+"/api", bytes.NewReader(Seal(&t.key, b)))
	if err != nil {
		return err
	}
	// Straight to it, never by a proxy.
	resp, err := (&http.Client{Transport: &http.Transport{DisableKeepAlives: true}}).Do(r)
	if errors.Is(err, syscall.ECONNREFUSED) || errors.Is(err, wsaRefused) {
		return ErrGone // it closes its port when nobody may go on
	} else if err != nil {
		return fmt.Errorf("%w: %w", ErrSilent, err)
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusGone || resp.StatusCode == http.StatusForbidden {
		return ErrGone
	}
	box, err := io.ReadAll(io.LimitReader(resp.Body, maxBody))
	if err != nil {
		return fmt.Errorf("%w: %w", ErrSilent, err)
	}
	raw, ok := Unseal(&t.key, box)
	var a answer
	if resp.StatusCode != http.StatusOK || !ok || json.Unmarshal(raw, &a) != nil || a.ID != q.ID || a.Op != "" {
		return ErrSilent
	}
	if a.Error != "" {
		return errors.New(a.Error)
	}
	if out == nil || len(a.Out) == 0 {
		return nil
	}
	return json.Unmarshal(a.Out, out)
}
