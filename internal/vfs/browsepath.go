package vfs

import (
	"net/url"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// BrowsePath is FolderAddress the other way: the path by which the browser
// opens the folder at a stable address of srv ("" when it isn't under it).
func BrowsePath(srv store.MountServer, addr string) string {
	addr = strings.TrimRight(addr, "/")
	_, rest, ok := strings.Cut(addr, "://")
	if !ok {
		return ""
	}
	segs := strings.Split(rest, "/")[1:]
	if srv.Protocol == "WebDAV" {
		for i, s := range segs {
			if u, err := url.PathUnescape(s); err == nil {
				segs[i] = u
			}
		}
	}
	// The server's own folder comes first in the address, not in the path.
	for i := 0; i <= len(segs); i++ {
		p := "/" + strings.Join(segs[i:], "/")
		if a, err := FolderAddress(srv, p); err == nil && strings.EqualFold(a, addr) {
			return p
		}
	}
	return ""
}
