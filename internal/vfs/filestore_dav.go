package vfs

import (
	"bytes"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// FileStore on WebDAV: browsing path p is the URL browsing uses
// (webdavURL), each segment escaped. Put sends the temp file with PUT and
// renames it with MOVE (Overwrite: T), or writes it in place.

// davItemURL is the URL of the file at browsing path p.
func davItemURL(srv store.MountServer, p string) string {
	return strings.TrimSuffix(webdavURL(srv, p), "/")
}

// davSend sends one request; header pairs are name, value.
func davSend(srv store.MountServer, method, target string, body []byte, header ...string) (int, error) {
	var r io.Reader
	if body != nil {
		r = bytes.NewReader(body)
	}
	req, err := http.NewRequest(method, target, r)
	if err != nil {
		return 0, userErr(i18n.T("vfs.err.badAddress"), err)
	}
	davAuth(req, srv)
	if body != nil {
		req.Header.Set("Content-Type", "application/octet-stream")
	}
	for i := 0; i+1 < len(header); i += 2 {
		req.Header.Set(header[i], header[i+1])
	}
	resp, err := clientFor(srv).Do(req)
	if err != nil {
		return 0, Humanize(err, EndpointOf(srv).Port)
	}
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 64<<10))
	resp.Body.Close()
	return resp.StatusCode, nil
}

// davWriteStatus words an HTTP error answer to a write.
func davWriteStatus(code int) error {
	switch code {
	case http.StatusForbidden:
		return &UserError{Message: i18n.T("vfs.err.noWritePermission"), Detail: "HTTP 403", refused: true}
	case http.StatusInsufficientStorage:
		return &UserError{Message: i18n.T("vfs.err.diskFull"), Detail: "HTTP 507", refused: true}
	}
	return httpStatusErr(code, "WebDAV")
}

// davMkcols makes folder p and its missing parents — from the site's root,
// so the server's own folder is made too when it doesn't exist yet (a
// fresh sync folder); the status of the last MKCOL is returned (201 made,
// 405 there already).
func davMkcols(srv store.MountServer, p string) (int, error) {
	item := davItemURL(srv, p)
	base := item
	if u, err := url.Parse(item); err == nil {
		base = u.Scheme + "://" + u.Host
	}
	code := http.StatusMethodNotAllowed
	acc := base
	for _, seg := range strings.Split(strings.Trim(item[len(base):], "/"), "/") {
		if seg == "" {
			continue
		}
		acc += "/" + seg
		c, err := davSend(srv, "MKCOL", acc+"/", nil)
		if err != nil {
			return 0, err
		}
		code = c
	}
	return code, nil
}

func davMakeFolder(srv store.MountServer, p string) error {
	code, err := davMkcols(srv, p)
	if err != nil {
		return err
	}
	if code == http.StatusCreated {
		return nil
	}
	// 405 is "there already" on most servers; make sure it is a folder.
	ms, err := propfind(srv, webdavURL(srv, p), "0")
	if err == nil {
		for _, r := range ms.Responses {
			for _, ps := range r.Propstat {
				if ps.Prop.ResourceType.Collection != nil {
					return nil
				}
			}
			if strings.HasSuffix(strings.TrimSpace(r.Href), "/") {
				return nil
			}
		}
	}
	if code >= 400 && code != http.StatusMethodNotAllowed {
		return davWriteStatus(code)
	}
	return &UserError{Message: i18n.T("vfs.err.notFolder", p)}
}

func davStoreList(srv store.MountServer, p string) ([]string, error) {
	return davListAt(srv, webdavURL(srv, p))
}

func davStoreGet(srv store.MountServer, p string) ([]byte, error) {
	return davGetURL(srv, davItemURL(srv, p))
}

func davGetURL(srv store.MountServer, target string) ([]byte, error) {
	req, err := http.NewRequest(http.MethodGet, target, nil)
	if err != nil {
		return nil, userErr(i18n.T("vfs.err.badAddress"), err)
	}
	davAuth(req, srv)
	resp, err := clientFor(srv).Do(req)
	if err != nil {
		return nil, Humanize(err, EndpointOf(srv).Port)
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusNotFound {
		return nil, ErrFileNotFound
	}
	if resp.StatusCode >= 400 {
		return nil, httpStatusErr(resp.StatusCode, "WebDAV")
	}
	b, err := io.ReadAll(io.LimitReader(resp.Body, fileStoreMax))
	if err != nil {
		return nil, Humanize(err, EndpointOf(srv).Port)
	}
	return b, nil
}

// davGivesUp are the answers no other way of writing gets round.
func davGivesUp(code int) bool {
	return code == http.StatusUnauthorized || code == http.StatusInsufficientStorage
}

func davStorePut(srv store.MountServer, p string, data []byte) error {
	return davPutURL(srv, davItemURL(srv, p), davItemURL(srv, storeTempName(p)), data, func() error {
		_, err := davMkcols(srv, p[:strings.LastIndex(p, "/")+1])
		return err
	})
}

// davPutURL writes the file beside its place and moves it there. Servers in
// front of cloud drives often refuse a part of that, some with a 500: a name
// that begins with a dot, a move onto a file. They get it in place. mkdir
// makes a missing folder; nil leaves it missing.
func davPutURL(srv store.MountServer, target, tmp string, data []byte, mkdir func() error) error {
	code, err := davSend(srv, http.MethodPut, tmp, data)
	if err != nil {
		return err
	}
	if (code == http.StatusConflict || code == http.StatusNotFound) && mkdir != nil {
		// The folder is missing: make it and its parents, then try again.
		if err := mkdir(); err != nil {
			return err
		}
		if code, err = davSend(srv, http.MethodPut, tmp, data); err != nil {
			return err
		}
	}
	if davGivesUp(code) {
		return davWriteStatus(code)
	}
	beside := code < 400
	defer func() {
		if beside {
			_, _ = davSend(srv, http.MethodDelete, tmp, nil) // gone already, once it was moved
		}
	}()
	move := func() (int, error) {
		return davSend(srv, "MOVE", tmp, nil, "Destination", target, "Overwrite", "T")
	}
	if beside {
		if code, err = move(); err != nil {
			return err
		}
		if code < 400 {
			return nil
		}
		if davGivesUp(code) {
			return davWriteStatus(code)
		}
	}
	if code, err = davPutWhole(srv, target, data); err != nil {
		return err
	}
	if code < 400 {
		return nil
	}
	first := code
	if !beside || davGivesUp(code) {
		return davWriteStatus(code) // nothing can be written here
	}
	// Neither onto the old file: it goes first. The new one lies beside it.
	if code, err = davSend(srv, http.MethodDelete, target, nil); err != nil {
		return err
	}
	if code >= 400 && code != http.StatusNotFound {
		return davWriteStatus(first)
	}
	if code, err = move(); err == nil && code < 400 {
		return nil
	}
	if code, err = davPutWhole(srv, target, data); err != nil {
		return err
	}
	if code >= 400 {
		return davWriteStatus(code)
	}
	return nil
}

// davPutWhole writes a file in place and reads it back: a lost connection
// leaves a part of it there, which is written once more.
func davPutWhole(srv store.MountServer, target string, data []byte) (code int, err error) {
	for range 2 {
		if code, err = davSend(srv, http.MethodPut, target, data); err == nil && code >= 400 {
			return code, nil
		}
		if got, gerr := davGetURL(srv, target); gerr == nil && bytes.Equal(got, data) {
			return http.StatusOK, nil
		} else if err == nil && gerr != nil {
			return code, nil // taken, but not to be read yet: some drives need a moment
		}
	}
	if err == nil {
		err = userErr(i18n.T("vfs.err.internalError"), errors.New("the file was not stored whole"))
	}
	return code, err
}

func davStoreDelete(srv store.MountServer, p string) error {
	code, err := davSend(srv, http.MethodDelete, davItemURL(srv, p), nil)
	if err != nil {
		return err
	}
	if code >= 400 && code != http.StatusNotFound {
		return davWriteStatus(code)
	}
	return nil
}
