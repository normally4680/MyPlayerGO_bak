package vfs

import (
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

func TestBrowsePath(t *testing.T) {
	for _, srv := range []store.MountServer{
		{Protocol: "SMB", Host: "nas"}, {Protocol: "SMB", Host: "nas", Path: "/media/films"},
		{Protocol: "WebDAV", Scheme: "https", Host: "dav.example", Port: 5006}, {Protocol: "WebDAV", Scheme: "http", Host: "dav.example", Port: 80, Path: "/dav"},
		{Protocol: "SFTP", Host: "nas", Port: 22}, {Protocol: "SFTP", Host: "nas", Port: 2222, Path: "/srv"}, {Protocol: "FTP", Host: "nas", Port: 21}, {Protocol: "NFS", Host: "nas", Path: "/export"},
	} {
		srv.ID = "x"
		srv = NormalizeServer(srv)
		for _, p := range []string{"/影片/怪诞小镇 (2012)/第 1 季", "/a#b/100% c", "/films"} {
			addr, err := FolderAddress(srv, p)
			if err != nil {
				t.Fatalf("%s%s %s: %v", srv.Protocol, srv.Path, p, err)
			}
			if got := BrowsePath(srv, addr); got != p {
				t.Errorf("%s%s: %s -> %s -> %q", srv.Protocol, srv.Path, p, addr, got)
			}
		}
		if got := BrowsePath(srv, "smb://other/films"); got != "" {
			t.Errorf("%s: another server's folder gave %q", srv.Protocol, got)
		}
	}
}
