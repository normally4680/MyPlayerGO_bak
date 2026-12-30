package vfs

import (
	"errors"
	"io"
	"io/fs"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"

	"github.com/hirochachacha/go-smb2"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/rfstest"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// A film's folder takes files on this PC and on every kind of share: whole,
// never over someone else's, and nothing stays beside them.
func TestSideFolderPut(t *testing.T) {
	const folder = "Film & 影片 #1 (2010) 100%"
	type tcase struct {
		name string
		srv  store.MountServer
		film string
	}
	var cases []tcase
	local := t.TempDir()
	dav, davDir := startDAV(t)
	for _, root := range []string{local, davDir} {
		_ = os.MkdirAll(filepath.Join(root, folder), 0o755)
		_ = os.WriteFile(filepath.Join(root, folder, "a.mkv"), []byte("v"), 0o644)
	}
	cases = append(cases, tcase{"local", store.MountServer{}, filepath.Join(local, folder, "a.mkv")},
		tcase{"WebDAV", dav, davItemURL(NormalizeServer(dav), "/"+folder+"/a.mkv")})
	for _, c := range startRemotes(t, rfstest.Files{"/media/" + folder + "/a.mkv": []byte("v")}) {
		srv := NormalizeServer(c.srv)
		l, err := ListDir(srv, "http://gw", "/"+folder)
		if err != nil || len(l.Entries) != 1 {
			t.Fatalf("%s: %v %+v", c.name, err, l.Entries)
		}
		cases = append(cases, tcase{c.name, c.srv, l.Entries[0].Media.Path})
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			dir, name, err := SideFolderOf(NormalizeServer(c.srv), c.film)
			if err != nil || name != "a.mkv" {
				t.Fatalf("%v %q", err, name)
			}
			read := func(name string) string { b, _ := dir.Read(name); return string(b) }
			const nfo = "片名 & #1 100%.nfo"
			if err := dir.Put(nfo, []byte("one, the longer"), false); err != nil {
				t.Fatal(err)
			}
			if err := dir.Put(nfo, []byte("other"), false); !errors.Is(err, fs.ErrExist) || read(nfo) != "one, the longer" {
				t.Errorf("over an existing file: %v, %q", err, read(nfo))
			}
			if err := dir.Put(nfo, []byte("two"), true); err != nil || read(nfo) != "two" {
				t.Errorf("replaced: %v, %q", err, read(nfo))
			}
			names := func() string {
				es, err := dir.List()
				if err != nil {
					t.Fatal(err)
				}
				var out []string
				for _, e := range es {
					out = append(out, e.Name)
				}
				if !sameNames(out, "a.mkv", nfo) && len(out) != 1 {
					t.Errorf("the folder holds %q", out)
				}
				return strings.Join(out, "|")
			}
			names()
			if err := dir.Remove(nfo); err != nil || names() != "a.mkv" {
				t.Errorf("removed: %v, %s", err, names())
			}
			if err := dir.Remove(nfo); err != nil {
				t.Errorf("removed twice: %v", err)
			}
			for _, bad := range []string{"", "..", "a/b", `a\b`} {
				if err := dir.Put(bad, nil, true); !errors.Is(err, fs.ErrInvalid) {
					t.Errorf("%q: %v", bad, err)
				}
			}
			// A folder that is gone isn't made again.
			gone := dir.Sub("gone")
			if err := gone.Put("x.nfo", []byte("x"), true); err == nil || WriteRefused(err) && c.name != "FTP" {
				t.Errorf("into a missing folder: %v", err)
			}
			if names() != "a.mkv" {
				t.Errorf("the missing folder was made: %s", names())
			}
		})
	}
}

// Names a Windows or SMB file system can't hold are refused before anything
// is written; other servers take them.
func TestSideFolderNames(t *testing.T) {
	smb := SideFolder{kind: "smb", srv: store.MountServer{Protocol: "SMB", Host: "127.0.0.1", Port: 1}, path: "s/d"}
	for _, bad := range []string{"What? Film.nfo", "A: B.nfo", `"x".nfo`, "a|b.nfo", "a*.nfo", "a<b>.nfo", "a\x01.nfo", "a.nfo ", "a.", "What\uf025 Film.nfo", "_RA56N~2.nfo", "_RA56N~2-poster.jpg", "FILM1~A7.nfo"} {
		if err := smb.Put(bad, nil, true); !errors.Is(err, fs.ErrInvalid) {
			t.Errorf("%q: %v", bad, err)
		}
		if err := (SideFolder{kind: "rfs"}).checkName(bad); err != nil {
			t.Errorf("%q elsewhere: %v", bad, err)
		}
		if err := (SideFolder{kind: "local"}).checkName(bad); (err != nil) != (runtime.GOOS == "windows" && !strings.Contains(bad, "~")) {
			t.Errorf("%q on this PC: %v", bad, err)
		}
	}
	for _, good := range []string{"片名 & #1 100% [x].nfo", "Movie~2.nfo", "A~1.nfo", "Episode 1~2.nfo"} {
		if err := smb.checkName(good); err != nil {
			t.Error(err)
		}
	}
}

// A name that is too long says so, however the server words it.
func TestSideFolderLongNames(t *testing.T) {
	long := strings.Repeat("长", 90) + ".nfo"
	if err := (SideFolder{kind: "rfs"}).checkName(long); !errors.Is(err, fs.ErrInvalid) {
		t.Error(err)
	}
	if runtime.GOOS == "linux" {
		dir := t.TempDir()
		if err := (SideFolder{kind: "local", path: dir}).Put(long, []byte("x"), false); !errors.Is(err, fs.ErrInvalid) {
			t.Errorf("on this PC: %v", err)
		}
		if es, _ := os.ReadDir(dir); len(es) != 0 {
			t.Errorf("left behind: %v", es)
		}
	}
	for _, code := range []uint32{statusObjectNameInvalid, statusNameTooLong} {
		err := writeErr(store.MountServer{Protocol: "SMB", Host: "nas"}, &smb2.ResponseError{Code: code})
		var ue *UserError
		if !errors.As(err, &ue) || !ue.badName || WriteRefused(err) || IsNotFound(err) {
			t.Errorf("%x: %+v", code, err)
		}
	}
}

// A WebDAV server that keeps the beginning of an upload that broke off, or
// takes none at all.
func TestSideFolderDavRefusals(t *testing.T) {
	for name, c := range map[string]struct {
		put     int  // the answer to a PUT; 0 takes it
		half    bool // it is kept in part, and the connection lost
		refused bool
	}{
		"read-only":   {put: 403, refused: true},
		"no PUT":      {put: 405, refused: true},
		"full":        {put: 507, refused: true},
		"its trouble": {put: 502},
		"broken off":  {half: true},
	} {
		var mu sync.Mutex
		files := map[string]string{}
		s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			mu.Lock()
			defer mu.Unlock()
			body, _ := io.ReadAll(r.Body)
			p := r.URL.Path
			switch b, there := files[p]; {
			case r.Method == "PUT" && c.put != 0:
				w.WriteHeader(c.put)
			case r.Method == "PUT" && strings.Contains(p, storeTempMark):
				w.WriteHeader(500) // in place, then
			case r.Method == "PUT":
				files[p] = string(body[:3])
				panic(http.ErrAbortHandler)
			case r.Method == "DELETE":
				delete(files, p)
			case !there:
				w.WriteHeader(404)
			default:
				_, _ = io.WriteString(w, b)
			}
		}))
		u, _ := url.Parse(s.URL)
		dir := SideFolder{kind: "dav", srv: NormalizeServer(store.MountServer{ID: "s", Protocol: "WebDAV", Address: s.URL + "/dav"}), path: "http://" + u.Host + "/dav/m/"}
		err := dir.Put("a.nfo", []byte("whole"), false)
		s.Close()
		if err == nil || WriteRefused(err) != c.refused || len(files) != 0 {
			t.Errorf("%s: %v (refused %v), left %v", name, err, WriteRefused(err), files)
		}
	}
	if WriteRefused(nil) || WriteRefused(errors.New("x")) || !WriteRefused(&fs.PathError{Op: "open", Path: "x", Err: fs.ErrPermission}) {
		t.Error("WriteRefused")
	}
}
