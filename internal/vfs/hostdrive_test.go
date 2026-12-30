//go:build hosttest

package vfs

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

const mb = 1 << 20

// line is a connection of a pretended drive: every 8 bytes say where they are.
type line struct {
	ctx  context.Context
	at   int64
	cut  int64 // it breaks here
	hang bool
}

func (l *line) Read(p []byte) (int, error) {
	if l.ctx.Err() != nil {
		return 0, l.ctx.Err()
	}
	if l.cut > 0 && l.at >= l.cut {
		if l.hang {
			<-l.ctx.Done()
			return 0, l.ctx.Err()
		}
		return 0, io.ErrUnexpectedEOF
	}
	n := min(len(p), 60<<10)
	if l.cut > 0 {
		n = int(min(int64(n), l.cut-l.at))
	}
	var w [8]byte
	for i := range n {
		off := l.at + int64(i)
		binary.LittleEndian.PutUint64(w[:], uint64(off&^7))
		p[i] = w[off&7]
	}
	l.at += int64(n)
	return n, nil
}
func (l *line) Close() error { return nil }

func right(t *testing.T, p []byte, off int64) {
	t.Helper()
	for i := 0; i+8 <= len(p); i += 4096 {
		if binary.LittleEndian.Uint64(p[i:]) != uint64(off)+uint64(i) {
			t.Fatalf("wrong bytes at %d", off+int64(i))
		}
	}
}

type opens struct {
	sync.Mutex
	at  []int64
	cut int64
	n   atomic.Int64
}

func (o *opens) stream(size int64, hang bool) *driveStream {
	return newDriveStream(size, func(ctx context.Context, from int64) (io.ReadCloser, error) {
		o.Lock()
		defer o.Unlock()
		o.at = append(o.at, from)
		l := &line{ctx: ctx, at: from, hang: hang}
		if o.cut > from {
			l.cut, o.cut = o.cut, 0
		}
		return l, nil
	})
}

// A film read as the player does, with blocks asked for ahead of it: one
// connection, another one for each jump.
func TestDriveReadsInOneGo(t *testing.T) {
	o := &opens{}
	const size = 400*mb + 123
	s := o.stream(size, false)
	f := newHostFile(&hostSource{raw: s, key: "drive-one-go", size: size, release: s.Close}, 8)
	defer f.Close()
	buf := make([]byte, 256<<10)
	for off := int64(0); off < 60*mb; off += int64(len(buf)) {
		if _, err := f.ReadAt(buf, off); err != nil {
			t.Fatal(err)
		}
		right(t, buf, off)
	}
	if len(o.at) != 1 || o.at[0] != 0 {
		t.Fatal("connections at", o.at)
	}
	for i, off := range []int64{300 * mb, 100 * mb, 200 * mb} {
		if _, err := f.ReadAt(buf, off); err != nil {
			t.Fatal(err)
		}
		right(t, buf, off)
		time.Sleep(50 * time.Millisecond)
		if len(o.at) != i+2 {
			t.Fatal("connections at", o.at)
		}
	}
	// The end of the file.
	n, err := f.ReadAt(buf, size-100)
	if n != 100 || err != io.EOF {
		t.Fatal(n, err)
	}
	if len(s.lanes) > driveLanes {
		t.Fatal(len(s.lanes), "connections at once")
	}
}

// The connection breaks, or brings nothing any more: on from there.
func TestDriveGoesOn(t *testing.T) {
	old := driveStall
	driveStall = 300 * time.Millisecond
	defer func() { driveStall = old }()
	for _, hang := range []bool{false, true} {
		o := &opens{cut: 5*mb + 77}
		s := o.stream(100*mb, hang)
		buf := make([]byte, mb)
		for off := int64(0); off < 10*mb; off += mb {
			if _, err := s.ReadAt(buf, off); err != nil {
				t.Fatal(err)
			}
			right(t, buf, off)
		}
		if len(o.at) != 2 || o.at[1] != 5*mb+77 {
			t.Fatal("connections at", o.at)
		}
		s.Close()
	}
}

func TestDriveSaysNo(t *testing.T) {
	no := errors.New("no")
	s := newDriveStream(mb, func(context.Context, int64) (io.ReadCloser, error) { return nil, no })
	if _, err := s.ReadAt(make([]byte, 10), 0); err != no {
		t.Fatal(err)
	}
	s.Close()
	if _, err := s.ReadAt(make([]byte, 10), 0); err == nil {
		t.Fatal("closed")
	}
}
