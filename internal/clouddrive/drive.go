// Package clouddrive opens cloud drives (网盘) by itself, where no other
// program can run beside the app: on iOS and tvOS. The desktop has OpenList
// for that (package drives).
//
// To the rest of the app a drive is a WebDAV server at an address that exists
// nowhere (drives.NewHost), here as there. A Set answers what is asked of
// those addresses, inside the process: folders and files are looked up at the
// drive itself, with the sign-in kept in the app's data.
//
// The drives were written after the source of OpenList, a fork of AList; each
// file names what it follows. This package is therefore under the GNU AGPL
// v3.0 (LICENSE in this folder), m115.go after 115driver under the MIT License.
package clouddrive

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/proxy"
)

// Item is a file or a folder of a drive.
type Item struct {
	ID   string
	Name string
	Size int64
	Mod  time.Time
	Dir  bool
	// Key is what the drive wants besides the ID for a link ("" for most).
	Key string
}

// Drive is one drive that is signed in to. Its errors are drives.ErrSignIn
// when the sign-in has ended, ErrBusy when it wants to be left alone, and
// ErrGone for a file that isn't there any more.
type Drive interface {
	// Root is the drive's first folder.
	Root() Item
	List(ctx context.Context, dir Item) ([]Item, error)
	// Open reads n bytes of f from the offset from.
	Open(ctx context.Context, f Item, from, n int64) (io.ReadCloser, error)
	// Check says whether the sign-in holds.
	Check(ctx context.Context) error
}

var (
	ErrBusy = errors.New("the drive wants fewer requests")
	ErrGone = errors.New("the file is not on the drive any more")
)

// Fault is what a drive says of a request it refused.
type Fault struct {
	Code    int
	Message string
	// Why is the beginning of what it wrote about a file it refused. It may
	// name the link: not for anybody's eyes.
	Why string
}

func (f *Fault) Error() string { return fmt.Sprintf("%s (%d)", f.Message, f.Code) }

// Secret is a sign-in as it is kept: cookies, tokens. save is told each
// change of it, which many drives make by themselves.
type Secret map[string]string

// kind is a drive this package knows.
type kind struct {
	open func(s Secret, save func(Secret)) Drive
	// signIn runs a sign-in with a code to scan; nil when there is none.
	signIn func(ctx context.Context, show func(Code)) (Secret, error)
	// page is the drive's sign-in page for a phone, which ends with a ticket;
	// ticket makes a sign-in of that. nil when there is none.
	page   func(ctx context.Context) (Page, error)
	ticket func(ctx context.Context, ticket string) (Secret, error)
}

var kinds = map[string]kind{}

// Known says this package opens drives of a kind ("quark").
func Known(id string) bool { _, ok := kinds[id]; return ok }

// Page is a sign-in page of a drive.
type Page struct {
	URL string `json:"url"`
	// Ends is how the address begins the page leads to in the end: all of
	// that one is the ticket. "" for a page that posts its ticket, 32 letters,
	// to its window.
	Ends string `json:"ends"`
}

// Code is a sign-in to be scanned with the drive's own app.
type Code struct {
	// Text is what the QR code says.
	Text string
	// Scanned: it was, and waits to be confirmed there.
	Scanned bool
}

// client asks the drives' services: no overall limit, for films are read
// with it too.
var client = &http.Client{Transport: newTransport()}

func newTransport() *http.Transport {
	t := http.DefaultTransport.(*http.Transport).Clone()
	t.Proxy = proxy.Public
	t.MaxIdleConnsPerHost = 4
	t.IdleConnTimeout = 60 * time.Second
	t.ResponseHeaderTimeout = 30 * time.Second
	t.ReadBufferSize = 64 << 10
	return t
}

// askLimit is how long a question to a drive's service may take.
const askLimit = 30 * time.Second
