package clouddrive

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// A television has no web page. For a drive that wants one it shows a code
// with its address in the home network and a key made for this once; the
// user's phone reads it, opens the app, signs in there for the television and
// sends the result, sealed for that key. Nothing of it stays on the phone.

const handScheme = "myplayergo://drive"

// Handing is a television that waits for a sign-in.
type Handing struct {
	// Code is what its QR code says.
	Code string

	kind string
	key  *ecdh.PrivateKey
	ln   net.Listener
	got  chan Secret
}

// HandHost is where a television listens, "" for its address in the home
// network; tests use 127.0.0.1.
var HandHost string

// homeAddress is this device's address in the home network.
func homeAddress() (string, error) {
	all, err := net.InterfaceAddrs()
	if err != nil {
		return "", err
	}
	for _, a := range all {
		if n, ok := a.(*net.IPNet); ok && n.IP.To4() != nil && n.IP.IsPrivate() {
			return n.IP.String(), nil
		}
	}
	return "", errors.New("not in a home network")
}

// WaitForPhone begins to wait for a sign-in to a drive of kind. name is what
// the television is called.
func WaitForPhone(kind, name string) (*Handing, error) {
	host := HandHost
	if host == "" {
		var err error
		if host, err = homeAddress(); err != nil {
			return nil, err
		}
	}
	key, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	ln, err := net.Listen("tcp4", net.JoinHostPort(host, "0"))
	if err != nil {
		return nil, err
	}
	q := url.Values{"kind": {kind}, "to": {ln.Addr().String()}, "key": {base64.RawURLEncoding.EncodeToString(key.PublicKey().Bytes())}, "name": {name}}
	h := &Handing{Code: handScheme + "?" + q.Encode(), kind: kind, key: key, ln: ln, got: make(chan Secret, 1)}
	srv := &http.Server{Handler: http.HandlerFunc(h.take), ReadTimeout: 10 * time.Second, WriteTimeout: 10 * time.Second}
	go func() { _ = srv.Serve(ln) }()
	return h, nil
}

// Wait gives the sign-in that came.
func (h *Handing) Wait(ctx context.Context) (Secret, error) {
	defer h.ln.Close()
	select {
	case s := <-h.got:
		return s, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

type sealed struct {
	Key []byte `json:"key"` // the phone's, made for this once
	Box []byte `json:"box"`
}

func (h *Handing) take(w http.ResponseWriter, r *http.Request) {
	var in sealed
	if r.Method != http.MethodPost || json.NewDecoder(io.LimitReader(r.Body, 64<<10)).Decode(&in) != nil {
		w.WriteHeader(http.StatusBadRequest)
		return
	}
	secret, err := h.unseal(in)
	if err != nil {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	select {
	case h.got <- secret:
	default: // one is enough
		w.WriteHeader(http.StatusConflict)
	}
}

// lock is the cipher both ends come to by their keys.
func lock(own *ecdh.PrivateKey, other *ecdh.PublicKey, tv, phone []byte, kind string) (cipher.AEAD, error) {
	shared, err := own.ECDH(other)
	if err != nil {
		return nil, err
	}
	key, err := hkdf.Key(sha256.New, shared, append(bytes.Clone(tv), phone...), "MyPlayerGO drive "+kind, 32)
	if err != nil {
		return nil, err
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

func (h *Handing) unseal(in sealed) (Secret, error) {
	phone, err := ecdh.X25519().NewPublicKey(in.Key)
	if err != nil {
		return nil, err
	}
	c, err := lock(h.key, phone, h.key.PublicKey().Bytes(), in.Key, h.kind)
	if err != nil {
		return nil, err
	}
	// The key is used once: so may be the number.
	b, err := c.Open(nil, make([]byte, c.NonceSize()), in.Box, nil)
	if err != nil {
		return nil, err
	}
	var s Secret
	if err := json.Unmarshal(b, &s); err != nil || len(s) == 0 {
		return nil, errors.New("nothing in it")
	}
	return s, nil
}

// Television is what a code read by the phone says.
type Television struct {
	Kind string `json:"kind"`
	Name string `json:"name"`

	to  string
	key *ecdh.PublicKey
}

// ReadCode reads a television's code. It has to lead to a device in the home
// network: a code can be put up by anybody.
func ReadCode(code string) (*Television, error) {
	u, err := url.Parse(code)
	if err != nil || !strings.HasPrefix(code, handScheme+"?") {
		return nil, errors.New("not a television's code")
	}
	q := u.Query()
	host, port, err := net.SplitHostPort(q.Get("to"))
	ip := net.ParseIP(host)
	if err != nil || port == "" || ip == nil || !(ip.IsPrivate() || ip.IsLoopback() && HandHost != "") {
		return nil, errors.New("not in a home network")
	}
	raw, err := base64.RawURLEncoding.DecodeString(q.Get("key"))
	if err != nil {
		return nil, err
	}
	key, err := ecdh.X25519().NewPublicKey(raw)
	if err != nil {
		return nil, err
	}
	if !Known(q.Get("kind")) {
		return nil, fmt.Errorf("unknown drive %q", q.Get("kind"))
	}
	return &Television{Kind: q.Get("kind"), Name: q.Get("name"), to: q.Get("to"), key: key}, nil
}

// Send gives the television its sign-in.
func (t *Television) Send(ctx context.Context, s Secret) error {
	own, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		return err
	}
	c, err := lock(own, t.key, t.key.Bytes(), own.PublicKey().Bytes(), t.Kind)
	if err != nil {
		return err
	}
	b, err := json.Marshal(s)
	if err != nil {
		return err
	}
	out, _ := json.Marshal(sealed{Key: own.PublicKey().Bytes(), Box: c.Seal(nil, make([]byte, c.NonceSize()), b, nil)})
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	r, err := http.NewRequestWithContext(ctx, http.MethodPost, "http://"+t.to+"/", bytes.NewReader(out))
	if err != nil {
		return err
	}
	// Straight to it, never by a proxy.
	resp, err := (&http.Client{Transport: &http.Transport{DisableKeepAlives: true}}).Do(r)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return &Fault{Code: resp.StatusCode, Message: "the television didn't take it"}
	}
	return nil
}
