package service

import (
	"strings"
	"testing"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

const twinPass = "correct horse battery"

func jellyOf(id, name, user, pass string) store.MountServer {
	return vfs.NormalizeServer(store.MountServer{ID: id, Name: name, Protocol: "Jellyfin", Scheme: "http", Host: "jf", Port: 8096, Username: user, Password: pass})
}

func addLogins(pc *testPC, srvs ...store.MountServer) {
	_ = pc.a.store.Update(func(s *store.State) { s.Servers = append(s.Servers, srvs...) })
}

// logins are a PC's servers as "name=user:password", by name.
func loginsAt(pc *testPC) map[string]string {
	out := map[string]string{}
	for _, s := range pc.a.store.Snapshot().Servers {
		if _, dup := out[s.Name]; dup {
			out[s.Name] = "twice"
			continue
		}
		out[s.Name] = s.Username + ":" + s.Password
	}
	return out
}

func wantLogins(t *testing.T, when string, pc *testPC, want map[string]string) {
	t.Helper()
	got := loginsAt(pc)
	if len(got) != len(want) {
		t.Errorf("%s: %v, want %v", when, got, want)
		return
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s: %s is %q, want %q", when, k, got[k], v)
		}
	}
}

func setPass(t *testing.T, pc *testPC) {
	t.Helper()
	pc.run(func(a *AppAPI) {
		if _, err := a.AccountPasswordSet("", twinPass); err != nil {
			t.Fatal(err)
		}
	})
}

func joinPass(t *testing.T, pc *testPC) {
	t.Helper()
	pc.run(func(a *AppAPI) {
		if _, err := a.AccountPasswordEnter(twinPass); err != nil {
			t.Fatal(err)
		}
	})
}

func tick(pc *testPC) { pc.run(func(a *AppAPI) { a.accountTick(false) }) }

// Two users of one Jellyfin reach the other PC as two servers, each with its
// login and its history; changing or removing one leaves the other.
func TestTwoLoginsOfOneServerSync(t *testing.T) {
	cheapLogins(t)
	dav, port := testDav(t)
	a := newTestPC(t, "Alice", port)
	addLogins(a, jellyOf("a1", "爸爸", "dad", "dad-pw"), jellyOf("a2", "孩子", "kid", "kid-pw"))
	_ = a.a.store.Update(func(s *store.State) {
		s.History = []store.HistoryEntry{
			{MediaID: "m", Title: "Film", Path: "/film.mkv", ServerID: "a1", PlayedAt: 10, PositionSec: 100, DurationSec: 1000, RemoteID: "f"},
			{MediaID: "m", Title: "Film", Path: "/film.mkv", ServerID: "a2", PlayedAt: 20, PositionSec: 200, DurationSec: 1000, RemoteID: "f"},
		}
	})
	a.sync(t)
	setPass(t, a)
	b := newTestPC(t, "Alice", port)
	b.sync(t)
	joinPass(t, b)
	both := map[string]string{"爸爸": "dad:dad-pw", "孩子": "kid:kid-pw"}
	wantLogins(t, "B", b, both)
	noSecretsIn(t, "twins", dav, []string{"dad-pw", "kid-pw", `"kid"`, `"dad"`})

	pos := map[string]float64{}
	st := b.a.store.Snapshot()
	for _, h := range st.History {
		if srv, ok := serverIn(st, h.ServerID); ok {
			pos[srv.Name] = h.PositionSec
		}
	}
	if pos["爸爸"] != 100 || pos["孩子"] != 200 {
		t.Errorf("history on B: %v", pos)
	}

	// The kid's password changes on B; A follows, dad's stays.
	_ = b.a.store.Update(func(s *store.State) {
		for i := range s.Servers {
			if s.Servers[i].Name == "孩子" {
				s.Servers[i].Password = "kid-new"
			}
		}
	})
	tick(b)
	b.sync(t)
	a.sync(t)
	wantLogins(t, "A after a change", a, map[string]string{"爸爸": "dad:dad-pw", "孩子": "kid:kid-new"})

	// Dad's goes on A; the kid's stays everywhere, also when dad comes back.
	_ = a.a.store.Update(func(s *store.State) { s.Servers = s.Servers[1:] })
	tick(a)
	a.sync(t)
	b.sync(t)
	a.sync(t)
	kid := map[string]string{"孩子": "kid:kid-new"}
	wantLogins(t, "A after a removal", a, kid)
	wantLogins(t, "B after a removal", b, kid)
	addLogins(a, jellyOf("a3", "爸爸", "dad", "dad-pw"))
	tick(a)
	a.sync(t)
	b.sync(t)
	wantLogins(t, "B with dad again", b, map[string]string{"爸爸": "dad:dad-pw", "孩子": "kid:kid-new"})
}

// Each PC added its own user before they shared an account: neither login
// goes to the other's server, and no server is lost.
func TestOwnLoginsMeetInAnAccount(t *testing.T) {
	cheapLogins(t)
	_, port := testDav(t)
	a := newTestPC(t, "Alice", port)
	addLogins(a, jellyOf("a1", "爸爸", "dad", "dad-pw"))
	a.sync(t)
	setPass(t, a)
	b := newTestPC(t, "Alice", port)
	addLogins(b, jellyOf("b1", "孩子", "kid", "kid-pw"))
	tick(b)
	joinPass(t, b)
	b.sync(t)
	a.sync(t)
	b.sync(t)
	both := map[string]string{"爸爸": "dad:dad-pw", "孩子": "kid:kid-pw"}
	wantLogins(t, "A", a, both)
	wantLogins(t, "B", b, both)
}

// Both PCs have both users, in another order: still two servers on each.
func TestTwinsInAnotherOrder(t *testing.T) {
	cheapLogins(t)
	_, port := testDav(t)
	a := newTestPC(t, "Alice", port)
	addLogins(a, jellyOf("a1", "爸爸", "dad", "dad-pw"), jellyOf("a2", "孩子", "kid", "kid-pw"))
	a.sync(t)
	setPass(t, a)
	b := newTestPC(t, "Alice", port)
	addLogins(b, jellyOf("b1", "孩子", "kid", "kid-pw"), jellyOf("b2", "爸爸", "dad", "dad-pw"))
	tick(b)
	joinPass(t, b)
	b.sync(t)
	a.sync(t)
	both := map[string]string{"爸爸": "dad:dad-pw", "孩子": "kid:kid-pw"}
	wantLogins(t, "A", a, both)
	wantLogins(t, "B", b, both)
}

// Once in step, another user name is the server's login changed.
func TestLoginRenamedElsewhere(t *testing.T) {
	cheapLogins(t)
	_, port := testDav(t)
	a := newTestPC(t, "Alice", port)
	addLogins(a, jellyOf("a1", "家", "dad", "dad-pw"))
	a.sync(t)
	setPass(t, a)
	b := newTestPC(t, "Alice", port)
	b.sync(t)
	joinPass(t, b)
	b.sync(t)
	_ = a.a.store.Update(func(s *store.State) { s.Servers[0].Username, s.Servers[0].Password = "family", "f-pw" })
	tick(a)
	a.sync(t)
	b.sync(t)
	wantLogins(t, "B", b, map[string]string{"家": "family:f-pw"})
}

// Without the 账户密码 both arrive, asking for their logins.
func TestTwinsWithoutLogins(t *testing.T) {
	_, port := testDav(t)
	a := newTestPC(t, "Alice", port)
	addLogins(a, jellyOf("a1", "爸爸", "dad", "dad-pw"), jellyOf("a2", "孩子", "kid", "kid-pw"))
	a.sync(t)
	b := newTestPC(t, "Alice", port)
	b.sync(t)
	b.sync(t)
	st := b.a.store.Snapshot()
	if len(st.Servers) != 2 {
		t.Fatalf("B: %+v", st.Servers)
	}
	for _, s := range st.Servers {
		if !s.NeedsLogin || s.Username != "" || strings.Contains(s.SyncKey, "kid") {
			t.Errorf("B: %+v", s)
		}
	}
	wantLogins(t, "A", a, map[string]string{"爸爸": "dad:dad-pw", "孩子": "kid:kid-pw"})
}

// A list saved by a page that doesn't know the sync key keeps the keys.
func TestSaveServersKeepsSyncKey(t *testing.T) {
	_, port := testDav(t)
	pc := newTestPC(t, "Alice", port)
	_ = pc.a.store.Update(func(s *store.State) {
		s.Servers = []store.MountServer{{ID: "one", Name: "a"}, {ID: "two", Name: "b", SyncKey: "k2"}}
	})
	if err := pc.a.SaveServers([]store.MountServer{{ID: "two", Name: "b2"}, {ID: "one", Name: "a"}, {ID: "new", Name: "c"}}); err != nil {
		t.Fatal(err)
	}
	got := pc.a.store.Snapshot().Servers
	if len(got) != 3 || got[0].SyncKey != "k2" || got[0].Name != "b2" || got[1].SyncKey != "" || got[2].SyncKey != "" {
		t.Errorf("%+v", got)
	}
}
