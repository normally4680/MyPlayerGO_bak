package service

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/mpv"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/streamua"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// resolvePlayable turns what the library and history store — stable
// addresses such as smb://host/share/file or a WebDAV URL — into what mpv
// opens: a URL of this run's local gateway. DisplayPath keeps the stable
// address, for history.
func (a *AppAPI) resolvePlayable(req mpv.PlayRequest) (mpv.PlayRequest, error) {
	if req.DisplayPath == "" {
		req.DisplayPath = req.Path
	}
	// An NFS item of an earlier version: the UNC path of Windows' NFS client.
	if srv, ok := a.serverByID(req.ServerID); ok && srv.Protocol == "NFS" {
		if addr, ok := vfs.NFSFromUNC(srv, req.Path); ok {
			req.Path = addr
		}
	}
	if srv, ok := a.serverByID(req.ServerID); ok && len(srv.Lines) > 1 {
		req.Path, req.DisplayPath = vfs.ToLine(srv, req.Path), vfs.ToLine(srv, req.DisplayPath)
	}
	if discReq, handled, err := a.resolveDiscPlayable(req); handled || err != nil {
		return discReq, err
	}
	p := req.Path

	// A gateway URL of an earlier run (old history entries): move it to
	// this run's gateway, and remember the stable form if we can.
	if strings.HasPrefix(p, "http://127.0.0.1:") && strings.Contains(p, "/stream/") {
		if i := strings.Index(p, "/stream/"); i > 0 {
			req.Path = a.gateway.BaseURL + p[i:]
		}
		return req, nil
	}

	srv, ok := a.serverByID(req.ServerID)
	if !ok {
		return req, nil
	}
	switch srv.Protocol {
	case "SMB":
		if !strings.HasPrefix(strings.ToLower(p), "smb://") {
			return req, nil
		}
		u, ok := a.fileGatewayURL(srv, p)
		if !ok {
			return req, errors.New(i18n.T("svc.err.smbParse", p))
		}
		req.Path = u
	case "WebDAV", "NFS", "SFTP", "FTP":
		if u, ok := a.fileGatewayURL(srv, p); ok {
			req.Path = u
		}
	case vfs.Feiniu:
		u, ok, err := vfs.FeiniuPlayable(srv, a.gateway.BaseURL, p)
		if err != nil {
			return req, err
		}
		if ok {
			req.Path = u
		}
	case "Jellyfin", "Emby", "Plex":
		// A stream address is signed with the current session: the history
		// keeps it without its token, and an old token may have expired.
		if !store.IsMediaStream(p) {
			return req, nil
		}
		bare := store.StripMediaToken(p)
		u, err := url.Parse(bare)
		if err != nil || !strings.EqualFold(u.Hostname(), vfs.EndpointOf(srv).Host) {
			return req, nil
		}
		param := store.MediaTokenParam(srv.Protocol)
		tok, _, err := vfs.MediaServerToken(srv)
		if err != nil {
			if strings.Contains(p, param+"=") {
				return req, nil // try the address as it was
			}
			return req, err
		}
		q := u.Query()
		q.Set(param, tok)
		u.RawQuery = q.Encode()
		req.Path = u.String()
		req.DisplayPath = bare
	}
	return req, nil
}

// fileGatewayURL is the address of this run's gateway that serves addr, a
// file of srv (SMB, WebDAV, NFS, SFTP, FTP), to mpv.
func (a *AppAPI) fileGatewayURL(srv store.MountServer, addr string) (string, bool) {
	switch srv.Protocol {
	case "SMB":
		if !strings.HasPrefix(strings.ToLower(addr), "smb://") {
			return "", false
		}
		_, sharePath, found := strings.Cut(addr[len("smb://"):], "/")
		if !found || sharePath == "" {
			return "", false
		}
		return fmt.Sprintf("%s/stream/smb/%s?path=%s", a.gateway.BaseURL, url.PathEscape(srv.ID), url.QueryEscape(sharePath)), true
	case "WebDAV":
		if !vfs.OnHTTPServer(srv, addr) {
			return "", false
		}
		return fmt.Sprintf("%s/stream/webdav/%s?target=%s", a.gateway.BaseURL, url.PathEscape(srv.ID), url.QueryEscape(addr)), true
	case "NFS", "SFTP", "FTP":
		if cp, ok := vfs.RemoteConnPath(srv, addr); ok {
			return vfs.RemoteStreamURL(a.gateway.BaseURL, srv, cp), true
		}
	}
	return "", false
}

// isRemoteFSPath reports whether p is an address of serverID's NFS, SFTP
// or FTP server.
func (a *AppAPI) isRemoteFSPath(serverID, p string) bool {
	srv, ok := a.serverByID(serverID)
	if !ok || !vfs.IsRemoteFS(srv.Protocol) {
		return false
	}
	_, ok = vfs.RemoteConnPath(srv, p)
	return ok
}

// resolveStrm finds what a .strm item plays from — either an Emby/Jellyfin
// media-server item or a standalone .strm file on disk or a mounted share.
// DisplayPath always keeps the .strm's own stable address for history,
// subtitles, scraping and VR detection.
func (a *AppAPI) resolveStrm(req mpv.PlayRequest) (mpv.PlayRequest, error) {
	if srv, ok := a.serverByID(req.ServerID); ok && store.IsMediaStream(req.Path) {
		ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
		defer cancel()
		t, ok, err := vfs.ResolveStrm(ctx, srv, req.Path)
		if !ok || err != nil {
			return req, err
		}
		if req.DisplayPath == "" {
			req.DisplayPath = store.StripMediaToken(req.Path)
		}
		req.Path, req.UserAgent, req.Referrer = t.URL, t.UserAgent, t.Referrer
		streamua.Note(t.URL, t.UserAgent)
		return req, nil
	}
	if !vfs.IsStrmFile(req.Path) && !vfs.IsStrmFile(req.DisplayPath) {
		return req, nil
	}
	return a.resolveStrmFile(req)
}

func (a *AppAPI) resolveStrmFile(req mpv.PlayRequest) (mpv.PlayRequest, error) {
	if req.DisplayPath == "" {
		req.DisplayPath = req.Path
	}
	cur := req.Path
	seen := map[string]bool{}
	for hop := 0; hop < 2; hop++ {
		if seen[cur] {
			return req, &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmUnsupported")}
		}
		seen[cur] = true
		data, baseDir, err := a.readStrmSource(cur)
		if err != nil {
			return req, err
		}
		t, err := vfs.ParseStrmContent(data, baseDir)
		if err != nil {
			return req, err
		}
		if t.LocalPath {
			fi, err := os.Stat(t.URL)
			if err != nil || fi.IsDir() {
				return req, &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmMissingTarget")}
			}
			if vfs.IsStrmFile(t.URL) {
				cur = t.URL
				continue
			}
		}
		req.Path = t.URL
		if !t.LocalPath {
			if ua := streamua.Clean(t.UserAgent); ua != "" {
				req.UserAgent = ua
				streamua.Note(t.URL, ua)
			}
			if ref := streamua.Clean(t.Referrer); ref != "" {
				req.Referrer = ref
			}
		}
		return req, nil
	}
	return req, &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmUnsupported")}
}

// Only the in-process gateway is a valid source. Leave the proxy settings
// for media playback untouched and share idle connections between entries.
var strmGatewayClient = &http.Client{
	Transport: &http.Transport{Proxy: nil, IdleConnTimeout: 90 * time.Second},
	Timeout:   20 * time.Second,
}

// readStrmSource reads up to vfs.StrmMaxBytes+1 bytes from either our local
// gateway (SMB, WebDAV, NFS, SFTP, FTP, cloud drives) or a local file on disk.
func (a *AppAPI) readStrmSource(src string) (data []byte, baseLocalDir string, err error) {
	if strings.HasPrefix(src, "http://") || strings.HasPrefix(src, "https://") {
		if a.gateway == nil || !strings.HasPrefix(src, a.gateway.BaseURL+"/") {
			return nil, "", &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: i18n.T("vfs.err.strmUnsupported")}
		}
		resp, err := strmGatewayClient.Get(src)
		if err != nil {
			return nil, "", &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: err.Error()}
		}
		defer resp.Body.Close()
		if resp.StatusCode >= 400 {
			return nil, "", &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: fmt.Sprintf("HTTP %d", resp.StatusCode)}
		}
		b, err := io.ReadAll(io.LimitReader(resp.Body, vfs.StrmMaxBytes+1))
		if err != nil {
			return nil, "", &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: err.Error()}
		}
		return b, "", nil
	}
	f, err := os.Open(src)
	if err != nil {
		return nil, "", &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: err.Error()}
	}
	defer f.Close()
	b, err := io.ReadAll(io.LimitReader(f, vfs.StrmMaxBytes+1))
	if err != nil {
		return nil, "", &vfs.UserError{Message: i18n.T("vfs.err.strmNoVideo"), Detail: err.Error()}
	}
	return b, filepath.Dir(src), nil
}
