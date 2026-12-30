//go:build ios || hosttest

package vfs

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sync"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// A cloud drive counts the requests it gets, and slows down or locks out who
// sends many. So a film there isn't read block by block: a connection is
// opened where the reading begins and goes on to the end of the file; a jump
// opens another one. The blocks wait for their turn in it.

const (
	// driveNear is how far ahead of a connection a block may lie to be waited
	// for (the read-ahead asks for several at once), or read up to.
	driveNear = 32 << 20
	// driveSkip is how much is read and thrown away at most to get there.
	driveSkip = 4 << 20
	// driveLanes: the film itself, and its index or its sound elsewhere.
	driveLanes = 2
)

var (
	// driveStall is how long a connection may bring nothing.
	driveStall = 20 * time.Second
	// driveWait is how long a block waits for the ones before it.
	driveWait = 400 * time.Millisecond
	// driveGather is how long one waits for blocks that come before it.
	driveGather = 15 * time.Millisecond
)

type driveLane struct {
	body   io.ReadCloser
	cancel context.CancelFunc
	pos    int64
	busy   bool
	used   time.Time
	turn   int // how often it was opened somewhere else
}

type driveStream struct {
	size int64
	open func(ctx context.Context, from int64) (io.ReadCloser, error)

	mu     sync.Mutex
	turn   *sync.Cond
	lanes  []*driveLane
	want   map[int64]int // the offsets that wait
	closed bool
}

func newDriveStream(size int64, open func(ctx context.Context, from int64) (io.ReadCloser, error)) *driveStream {
	s := &driveStream{size: size, open: open, want: map[int64]int{}}
	s.turn = sync.NewCond(&s.mu)
	return s
}

// driveFile is a file of a cloud drive as the player reads it.
func driveFile(srv store.MountServer, rawURL string, size int64) *driveStream {
	return newDriveStream(size, func(ctx context.Context, from int64) (io.ReadCloser, error) {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
		if err != nil {
			return nil, err
		}
		req.Header.Set("Range", fmt.Sprintf("bytes=%d-", from))
		resp, err := streamClientFor(srv).Do(req)
		if err != nil {
			return nil, err
		}
		if resp.StatusCode != http.StatusPartialContent {
			resp.Body.Close()
			return nil, httpStatusErr(resp.StatusCode, "WebDAV")
		}
		return resp.Body, nil
	})
}

func (l *driveLane) close() {
	if l.cancel != nil {
		l.cancel()
	}
	if l.body != nil {
		_ = l.body.Close()
	}
	l.body, l.cancel = nil, nil
}

// errDriveSkipped: the connection this block waited for went elsewhere, after
// a jump. Mostly it was read ahead and nobody wants it any more; who does asks
// again.
var errDriveSkipped = errors.New("skipped")

// take gives the connection that reads at off, opened there if need be.
func (s *driveStream) take(off int64) (*driveLane, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.want[off]++
	defer func() {
		if s.want[off]--; s.want[off] == 0 {
			delete(s.want, off)
		}
	}()
	since := time.Now()
	var hope *driveLane
	turn := 0
	for {
		if hope != nil && hope.turn != turn {
			return nil, errDriveSkipped
		}
		if s.closed {
			return nil, errors.New("closed")
		}
		var near, idle *driveLane
		for _, l := range s.lanes {
			switch {
			case !l.busy && l.body != nil && l.pos == off:
				l.busy = true
				return l, nil
			case (l.busy || l.body != nil) && l.pos <= off && off-l.pos < driveNear && (near == nil || l.pos > near.pos):
				near = l
			}
			if !l.busy && (idle == nil || l.used.Before(idle.used)) {
				idle = l
			}
		}
		waited := time.Since(since)
		if near != nil {
			// The blocks before this one are on their way: soon it is its
			// turn. When none comes any more it goes there by itself.
			if near.busy || s.before(off) || waited < driveWait || time.Since(near.used) < driveWait {
				hope, turn = near, near.turn
				s.rest()
				continue
			}
			if off-near.pos <= driveSkip {
				near.busy = true
				return near, nil
			}
		}
		// The read-ahead may be here sooner than the block it is ahead of:
		// a connection begins at the first of them.
		if waited < driveGather || s.before(off) {
			s.restFor(driveGather)
			continue
		}
		if len(s.lanes) < driveLanes {
			l := &driveLane{busy: true, pos: off}
			s.lanes = append(s.lanes, l)
			return l, nil
		}
		if idle != nil {
			idle.close()
			idle.busy, idle.pos = true, off
			idle.turn++
			return idle, nil
		}
		s.rest()
	}
}

// before says a block shortly before off waits as well.
func (s *driveStream) before(off int64) bool {
	for w := range s.want {
		if w < off && off-w < driveNear {
			return true
		}
	}
	return false
}

// rest waits until a connection is free, or a moment has passed.
func (s *driveStream) rest() { s.restFor(driveWait / 4) }

func (s *driveStream) restFor(d time.Duration) {
	t := time.AfterFunc(d, s.turn.Broadcast)
	s.turn.Wait()
	t.Stop()
}

func (s *driveStream) give(l *driveLane) {
	s.mu.Lock()
	l.busy, l.used = false, time.Now()
	if s.closed {
		l.close()
	}
	s.mu.Unlock()
	s.turn.Broadcast()
}

// ReadAt fills p from off.
func (s *driveStream) ReadAt(p []byte, off int64) (int, error) {
	if off >= s.size {
		return 0, io.EOF
	}
	short := int64(len(p)) > s.size-off
	if short {
		p = p[:s.size-off]
	}
	l, err := s.take(off)
	if err != nil {
		return 0, err
	}
	defer s.give(l)
	n := 0
	for try := 0; n < len(p); {
		at := off + int64(n)
		if l.body == nil {
			ctx, cancel := context.WithCancel(context.Background())
			body, err := s.open(ctx, at)
			if err != nil {
				cancel()
				// Without network, or a drive that says no: asked again
				// once, the player tries by itself after that.
				if try++; try > 1 || NeedsSignIn(err) {
					return n, err
				}
				time.Sleep(700 * time.Millisecond)
				continue
			}
			s.mu.Lock()
			l.body, l.cancel, l.pos = body, cancel, at
			s.mu.Unlock()
		}
		if l.pos < at {
			err = s.fill(l, nil, at-l.pos)
		} else {
			var m int
			m, err = s.fillInto(l, p[n:])
			n += m
			if m > 0 {
				try = 0
			}
		}
		if err != nil {
			// The connection ended (the app was away, the link ran out): on
			// with a new one from here.
			s.mu.Lock()
			l.close()
			s.mu.Unlock()
			if try++; try > 3 {
				return n, err
			}
		}
	}
	if short {
		return n, io.EOF
	}
	return n, nil
}

func (s *driveStream) fillInto(l *driveLane, p []byte) (int, error) {
	stall := time.AfterFunc(driveStall, l.cancel)
	defer stall.Stop()
	n := 0
	for n < len(p) {
		m, err := l.body.Read(p[n:])
		n += m
		s.mu.Lock()
		l.pos += int64(m)
		s.mu.Unlock()
		if n == len(p) {
			break
		}
		if err != nil {
			if err == io.EOF {
				err = io.ErrUnexpectedEOF
			}
			return n, err
		}
		stall.Reset(driveStall)
	}
	return n, nil
}

// fill reads n bytes nobody wants.
func (s *driveStream) fill(l *driveLane, buf []byte, n int64) error {
	if buf == nil {
		buf = make([]byte, min(n, 256<<10))
	}
	for n > 0 {
		m, err := s.fillInto(l, buf[:min(n, int64(len(buf)))])
		n -= int64(m)
		if err != nil {
			return err
		}
	}
	return nil
}

func (s *driveStream) Close() {
	s.mu.Lock()
	s.closed = true
	for _, l := range s.lanes {
		if l.busy {
			if l.cancel != nil {
				l.cancel() // its read ends, and closes it
			}
		} else {
			l.close()
		}
	}
	s.mu.Unlock()
	s.turn.Broadcast()
}
