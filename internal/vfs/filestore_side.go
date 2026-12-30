package vfs

import (
	"bytes"
	"crypto/sha1"
	"encoding/hex"
	"errors"
	"fmt"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"syscall"

	"github.com/hirochachacha/go-smb2"
)

// Small files the app keeps beside the films (NFOs, posters), written into a
// SideFolder the way a FileStore writes: a temp file, then a rename.

// Put writes the file name in the folder. With replace it takes the place of
// one that is there; without, one that is there stays (fs.ErrExist). The
// folder is never made: a film's folder that is gone stays gone. A name that
// can't be used there is fs.ErrInvalid.
func (f SideFolder) Put(name string, data []byte, replace bool) error {
	err := f.put(name, data, replace)
	var ue *UserError
	if isBadName(err) || errors.As(err, &ue) && ue.badName {
		return fmt.Errorf("%q: %w", name, fs.ErrInvalid)
	}
	return err
}

func (f SideFolder) put(name string, data []byte, replace bool) error {
	if err := f.checkName(name); err != nil {
		return err
	}
	if !replace {
		there, err := f.has(name)
		if err != nil {
			return err
		}
		if there {
			return fs.ErrExist
		}
	}
	tmp := sideTempName(name)
	switch f.kind {
	case "local":
		target, tmp := filepath.Join(f.path, name), filepath.Join(f.path, tmp)
		err := os.WriteFile(tmp, data, 0o644)
		if err == nil {
			err = os.Rename(tmp, target)
		}
		if err != nil {
			_ = os.Remove(tmp)
		}
		return err
	case "smb":
		share, rel, _ := strings.Cut(f.path, "/")
		return smbPut(f.srv, share, path.Join(rel, name), path.Join(rel, tmp), data, false)
	case "rfs":
		return rfsPut(f.srv, path.Join(f.path, name), path.Join(f.path, tmp), data, false)
	case "dav":
		err := davPutURL(f.srv, f.davURL(name), f.davURL(tmp), data, nil)
		if err != nil {
			// Written in place and broken off: no part of it stays.
			if got, gerr := davGetURL(f.srv, f.davURL(name)); gerr == nil && len(got) < len(data) && bytes.HasPrefix(data, got) {
				_, _ = davSend(f.srv, http.MethodDelete, f.davURL(name), nil)
			}
		}
		return err
	}
	return ErrSideUnsupported
}

// Remove deletes the file name; one that is already gone is not an error.
func (f SideFolder) Remove(name string) error {
	if err := f.checkName(name); err != nil {
		return err
	}
	switch f.kind {
	case "local":
		if err := os.Remove(filepath.Join(f.path, name)); err != nil && !errors.Is(err, fs.ErrNotExist) {
			return err
		}
		return nil
	case "smb":
		share, rel, _ := strings.Cut(f.path, "/")
		err := withSMBShare(f.srv, share, func(sh *smb2.Share) error { return sh.Remove(path.Join(rel, name)) })
		if err == nil || IsNotFound(err) {
			return nil
		}
		return writeErr(f.srv, err)
	case "rfs":
		return rfsRemove(f.srv, path.Join(f.path, name))
	case "dav":
		code, err := davSend(f.srv, http.MethodDelete, f.davURL(name), nil)
		if err != nil {
			return err
		}
		if code >= 400 && code != http.StatusNotFound {
			return davWriteStatus(code)
		}
		return nil
	}
	return ErrSideUnsupported
}

// has says whether the folder has a file or folder of that name, asked anew.
func (f SideFolder) has(name string) (bool, error) {
	var err error
	switch f.kind {
	case "local":
		_, err = os.Lstat(filepath.Join(f.path, name))
	case "smb":
		share, rel, _ := strings.Cut(f.path, "/")
		err = withSMBShare(f.srv, share, func(sh *smb2.Share) error {
			_, err := sh.Stat(path.Join(rel, name))
			return err
		})
	case "rfs":
		err = withRFS(f.srv, func(c rfsConn) error {
			_, err := c.Stat(path.Join(f.path, name))
			return err
		})
	case "dav":
		_, err = propfind(f.srv, f.davURL(name), "0")
	default:
		return false, ErrSideUnsupported
	}
	if err == nil {
		return true, nil
	}
	if IsNotFound(err) {
		return false, nil
	}
	return false, err
}

func (f SideFolder) davURL(name string) string {
	return strings.TrimSuffix(f.path, "/") + "/" + url.PathEscape(name)
}

// checkName refuses names that aren't one, and on SMB and Windows those the
// file system can't hold (fs.ErrInvalid): a server shows such a file under a
// name it made up, and one named after that would belong to nothing.
// Samba's are short ones: "_RA56N~2.MKV".
func (f SideFolder) checkName(name string) error {
	bad := name == "" || name == "." || name == ".." || strings.ContainsAny(name, `/\`)
	if f.kind == "smb" || f.kind == "local" && runtime.GOOS == "windows" {
		bad = bad || strings.HasSuffix(name, ".") || strings.HasSuffix(name, " ") || strings.ContainsFunc(name, func(r rune) bool {
			// Samba and macOS put what is forbidden at U+F001…U+F0FF.
			return r < 0x20 || strings.ContainsRune(`<>:"|?*`, r) || r >= 0xF001 && r <= 0xF0FF
		})
		bad = bad || f.kind == "smb" && reMangled.MatchString(name)
	}
	// SFTP and FTP servers don't say that a name is too long.
	bad = bad || f.kind == "rfs" && len(name) > 255
	if bad {
		return fmt.Errorf("%q: %w", name, fs.ErrInvalid)
	}
	return nil
}

// reMangled is the start of a name made after one of Samba's short ones.
var reMangled = regexp.MustCompile(`^(?:[0-9A-Z_]{6}~[0-9A-Z]|[0-9A-Z_]{5}~[0-9A-Z]{2})[.-]`)

// sideTempName is the temp file of name, always the same on one computer:
// what a lost connection left behind is written over the next time. It is
// short, as the name may be as long as names can be.
func sideTempName(name string) string {
	host, _ := os.Hostname()
	h := sha1.Sum([]byte(host + "\x00" + name))
	return storeTempMark + hex.EncodeToString(h[:6])
}

// WriteRefused says that err is a place that takes no files: read-only, not
// allowed for this account, or full.
func WriteRefused(err error) bool {
	if err == nil {
		return false
	}
	var ue *UserError
	if errors.As(err, &ue) {
		switch ue.status {
		case http.StatusUnauthorized, http.StatusForbidden, http.StatusMethodNotAllowed, http.StatusNotImplemented:
			return true
		}
		return ue.refused
	}
	const writeProtect, diskFull, handleDiskFull = syscall.Errno(19), syscall.Errno(112), syscall.Errno(39) // Windows
	if runtime.GOOS == "windows" && (errors.Is(err, writeProtect) || errors.Is(err, diskFull) || errors.Is(err, handleDiskFull)) {
		return true
	}
	return isNoWrite(err) || errors.Is(err, syscall.EROFS) || errors.Is(err, syscall.ENOSPC)
}
