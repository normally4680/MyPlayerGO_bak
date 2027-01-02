package service

import (
	"encoding/json"
	"strings"
	"testing"
	"time"

	"github.com/egoist/mygo"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/phonelink"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// phoneCode opens the code of a television on this computer alone, and keeps
// what it is told.
func phoneCode(t *testing.T, a *AppAPI) (code string, news func() string) {
	t.Helper()
	phonelink.Host = "127.0.0.1"
	said := make(chan string, 64)
	mygo.Host.Emit = func(name string, payload []byte) {
		if name == PhoneNewsEvent.Name() {
			var n PhoneNews
			_ = json.Unmarshal(payload, &n)
			said <- strings.TrimSpace(n.Phase + " " + n.Name)
		}
	}
	closePhone() // each television of a test has its own
	c, err := a.HostPhoneOpen("客厅")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(closePhone)
	if !strings.HasPrefix(c.App, "myplayergo://tv?") {
		t.Errorf("the app's link: %s", c.App)
	}
	return c.Address, func() string {
		var all []string
		for {
			select {
			case s := <-said:
				all = append(all, s)
			case <-time.After(150 * time.Millisecond):
				return strings.Join(all, ", ")
			}
		}
	}
}

func closePhone() {
	phone.Lock()
	defer phone.Unlock()
	if phone.srv != nil {
		phone.srv.Close()
		phone.srv = nil
	}
}

func asks[T any](t *testing.T, code, op string, in any) (T, error) {
	t.Helper()
	var out T
	return out, phoneTell(code, 20*time.Second, op, in, &out)
}

// A page in a phone's browser: a server with a wrong password stays out, with
// the right one it is added once, its folders can be looked into, and an
// account there is signed in to.
func TestPhonePageAddsAndSignsIn(t *testing.T) {
	cheapLogins(t)
	_, port := testDav(t)
	const pass = "correct horse battery"
	aliceInCloud(t, port, pass)

	tv := newFreshPC(t)
	tv.run(func(a *AppAPI) {
		code, news := phoneCode(t, a)
		h, err := asks[PhoneHello](t, code, "hello", nil)
		if err != nil || h.Name != "客厅" || h.Account != "" || len(h.Servers) != 0 {
			t.Fatalf("hello: %+v %v", h, err)
		}
		srv := davServer("", port)
		bad := srv
		bad.Password = "wrong"
		if r, err := asks[PhoneAdded](t, code, "add", map[string]any{"server": bad}); err != nil || r.OK || r.Message == "" {
			t.Errorf("a wrong password: %+v %v", r, err)
		}
		if n := len(a.store.Snapshot().Servers); n != 0 {
			t.Fatalf("a refused server was kept: %d", n)
		}
		added, err := asks[PhoneAdded](t, code, "add", map[string]any{"server": srv})
		if err != nil || !added.OK {
			t.Fatalf("add: %+v %v", added, err)
		}
		if r, err := asks[PhoneAdded](t, code, "add", map[string]any{"server": srv}); err != nil || r.ID != added.ID {
			t.Errorf("added twice: %+v %v", r, err)
		}
		if got := news(); got != "here, testing DAV, failed DAV, testing DAV, added DAV, testing DAV, added DAV" {
			t.Errorf("news: %s", got)
		}
		h, _ = asks[PhoneHello](t, code, "hello", nil)
		if len(h.Servers) != 1 || !h.Servers[0].CanHold {
			t.Errorf("servers in hello: %+v", h.Servers)
		}
		if raw, _ := json.Marshal(h); strings.Contains(string(raw), testDavPass) {
			t.Errorf("a password left the television")
		}
		_ = news()

		f, err := asks[PhoneFolder](t, code, "look", map[string]any{"id": added.ID, "path": "/"})
		if err != nil {
			t.Fatal(err)
		}
		if len(f.Accounts) == 0 && len(f.Folders) > 0 {
			f, err = asks[PhoneFolder](t, code, "look", map[string]any{"id": added.ID, "path": f.Folders[0].Path})
		}
		if err != nil || len(f.Accounts) != 1 || f.Accounts[0].Username != "Alice" {
			t.Fatalf("look: %+v %v", f, err)
		}
		in := map[string]any{"id": added.ID, "path": f.Path, "account": f.Accounts[0].ID, "password": "wrong"}
		if _, err := asks[PhoneSignedIn](t, code, "signin", in); err == nil {
			t.Errorf("signed in with a wrong password")
		}
		in["password"] = pass
		r, err := asks[PhoneSignedIn](t, code, "signin", in)
		if err == nil && r.Ask { // the server that was added counts as something of its own
			in["mode"] = cloudMerge
			r, err = asks[PhoneSignedIn](t, code, "signin", in)
		}
		if err != nil || r.Name != "Alice" {
			t.Fatalf("signin: %+v %v", r, err)
		}
		if nas, ok := serverByHost(a.store.Snapshot(), "nas"); !ok || nas.Password != "smb-secret" {
			t.Errorf("the account's servers: %+v", a.store.Snapshot().Servers)
		}
		if got := news(); !strings.HasSuffix(got, "signedIn Alice") {
			t.Errorf("news: %s", got)
		}
	})
}

// The iPhone app gives its servers and its account at once: nobody types the
// 账户密码, and a wrong key opens nothing.
func TestPhoneAppGives(t *testing.T) {
	cheapLogins(t)
	_, port := testDav(t)
	const pass = "correct horse battery"
	mine := aliceInCloud(t, port, pass)
	var g PhoneGive
	mine.run(func(a *AppAPI) {
		_ = a.store.Update(func(s *store.State) {
			d := davServer("srv-dav", port)
			s.Servers = append(s.Servers, d)
		})
		var err error
		if g, err = a.phoneGive([]string{"srv-dav", "nope"}, true); err != nil {
			t.Fatal(err)
		}
	})
	if len(g.Servers) != 1 || g.Servers[0].ID != "" || g.Servers[0].Password != testDavPass || g.Account == nil || g.Account.Key == "" {
		t.Fatalf("what is given: %+v", g)
	}

	tv := newFreshPC(t)
	tv.run(func(a *AppAPI) {
		code, news := phoneCode(t, a)
		// What a phone knows before it gives: the number both show, and what is there.
		h, err := a.HostPhoneRead(code)
		if err != nil || len(h.Check) != 4 || h.Check != phone.srv.Check() || h.Has == nil || len(h.Has) != 0 {
			t.Errorf("read: %+v %v", h, err)
		}
		if got := news(); got != "here" {
			t.Errorf("news after reading: %s", got)
		}
		bad := *g.Account
		bad.Key = strings.Repeat("A", len(bad.Key))
		r, err := asks[PhoneGiven](t, code, "give", map[string]any{"give": PhoneGive{Account: &bad}})
		if err != nil || r.SignedIn != "" || len(r.Failed) != 1 {
			t.Errorf("a wrong key: %+v %v", r, err)
		}
		r, err = asks[PhoneGiven](t, code, "give", map[string]any{"give": g})
		if err != nil || r.Ask || r.SignedIn != "Alice" || len(r.Added) != 1 || len(r.Failed) != 0 {
			t.Fatalf("give: %+v %v", r, err)
		}
		st := a.store.Snapshot()
		if nas, ok := serverByHost(st, "nas"); !ok || nas.Password != "smb-secret" {
			t.Errorf("the account's servers: %+v", st.Servers)
		}
		if _, ok := serverByHost(st, "127.0.0.1"); !ok {
			t.Errorf("the phone's server isn't there: %+v", st.Servers)
		}
		if got := news(); !strings.Contains(got, "signedIn Alice") || !strings.Contains(got, "added DAV") {
			t.Errorf("news: %s", got)
		}
		// This one reads itself: all it has is there. Logins of one server are told apart.
		if h, err := a.HostPhoneRead(code); err != nil || len(h.Has) != len(st.Servers) {
			t.Errorf("has: %+v %v", h, err)
		}
		_ = a.store.Update(func(s *store.State) {
			d := davServer("srv-other", port)
			d.Username = "somebody"
			s.Servers = append(s.Servers, d)
		})
		own := PhoneHello{}
		if err := phoneTell(code, 5*time.Second, "hello", nil, &own); err != nil || len(own.Servers) != len(st.Servers)+1 || own.Servers[len(st.Servers)].Username != "somebody" {
			t.Errorf("hello: %+v %v", own, err)
		}
	})

	// A television with records of its own asks first, and nothing happened yet.
	own := newFreshPC(t)
	_ = own.a.store.Update(func(s *store.State) { s.Settings.SeekForwardSec = 15 })
	own.run(func(a *AppAPI) {
		code, _ := phoneCode(t, a)
		r, err := asks[PhoneGiven](t, code, "give", map[string]any{"give": g})
		if err != nil || !r.Ask || len(r.Added) != 0 || len(a.store.Snapshot().Profiles) != 1 {
			t.Fatalf("it didn't ask: %+v %v", r, err)
		}
		r, err = asks[PhoneGiven](t, code, "give", map[string]any{"give": g, "mode": cloudNew})
		if err != nil || r.SignedIn != "Alice" || len(a.store.Snapshot().Profiles) != 2 {
			t.Errorf("as a new account: %+v %v", r, err)
		}
	})
}

// An account whose folder is on a server takes that server along.
func TestPhoneAppGivesAccountOnServer(t *testing.T) {
	cheapLogins(t)
	_, port := testDav(t)
	mine := newNamedLocalPC(t, "alice")
	_ = mine.a.store.Update(func(s *store.State) { s.Servers = []store.MountServer{davServer("srv-a-dav", port)} })
	var g PhoneGive
	mine.run(func(a *AppAPI) {
		if _, err := a.AccountCloudEnable(store.LocalProfile{SyncServerID: "srv-a-dav", SyncFolder: "/"}, cloudNew, ""); err != nil {
			t.Fatal(err)
		}
		var err error
		if g, err = a.phoneGive(nil, true); err != nil {
			t.Fatal(err)
		}
	})
	tv := newFreshPC(t)
	tv.run(func(a *AppAPI) {
		code, _ := phoneCode(t, a)
		r, err := asks[PhoneGiven](t, code, "give", map[string]any{"give": g})
		if err != nil || r.Ask || r.SignedIn != "alice" {
			t.Fatalf("give: %+v %v", r, err)
		}
		p, _ := a.activeProfile()
		st := a.store.Snapshot()
		if len(st.Servers) != 1 || p.SyncServerID != st.Servers[0].ID || p.SyncError != "" || !p.SyncEnabled {
			t.Errorf("signed in: %+v, servers %+v", p, st.Servers)
		}
	})
}
