package service

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"slices"
	"strings"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// Several logins on one server (two users of a Jellyfin) have the same
// address, by which the account's sync knows a server. The first keeps that
// key, as every version knows it; the others are twins, with a SyncKey of
// their own, and travel in sections of their own: v0.2.4 and older leave a
// section they don't know as it is, but would take a server they don't know
// in "servers" for one more of the same address, and its login for removed.
const (
	twinsSection      = "twins"
	twinLoginsSection = "twinLogins"
)

// loginSections hold ciphertexts, which come and go with the 账户密码.
var loginSections = []string{loginsSection, twinLoginsSection}

// forgetLogins takes the logins out of a ledger; false: there were none.
func (l *syncLedger) forgetLogins() bool {
	had := false
	for _, name := range loginSections {
		if _, ok := l.Sections[name]; ok {
			delete(l.Sections, name)
			had = true
		}
	}
	return had
}

// serverKey is a server's key in the sync: its address, and for a twin which
// one of that address it is.
func serverKey(s store.MountServer) string {
	id := serverIdentity(s)
	if id == "" || s.SyncKey == "" {
		return id
	}
	return id + "#" + s.SyncKey
}

func sameUser(a, b string) bool {
	return strings.EqualFold(strings.TrimSpace(a), strings.TrimSpace(b))
}

// twinKey names a login of a server the same on every device, without
// telling the user's name. It is kept once given (MountServer.SyncKey).
func twinKey(identity, user string) string {
	sum := sha256.Sum256([]byte("twin\x00" + identity + "\x00" + strings.ToLower(strings.TrimSpace(user))))
	return hex.EncodeToString(sum[:8])
}

/* ---------- The sections ---------- */

// syncTwinRec is a server with all its addresses.
type syncTwinRec struct {
	syncServerRec
	Lines []store.ServerLine `json:"lines,omitempty"`
}

func collectTwins(c *syncCtx) (map[string]localItem, bool) {
	out := map[string]localItem{}
	for _, s := range c.st.Servers {
		if s.SyncKey == "" || serverIdentity(s) == "" {
			continue
		}
		r := syncTwinRec{syncServerRec: serverRecOf(vfs.FirstLine(s))}
		if len(s.Lines) > 1 {
			r.Lines = s.Lines
		}
		out[serverKey(s)] = localItem{V: mustJSON(r)}
	}
	return out, true
}

func applyTwins(c *syncCtx, ch syncChanges) map[string]bool {
	failed := map[string]bool{}
	_ = c.a.store.Update(func(st *store.State) {
		out := st.Servers[:0:0]
		for _, s := range st.Servers {
			if s.SyncKey == "" || !slices.Contains(ch.Del, serverKey(s)) {
				out = append(out, s)
			}
		}
		for i, k := range sortedKeys(ch.Set) {
			identity, key, ok := strings.Cut(k, "#")
			var r syncTwinRec
			if json.Unmarshal(ch.Set[k], &r) != nil || !ok || key == "" {
				continue
			}
			j := slices.IndexFunc(out, func(s store.MountServer) bool { return serverKey(s) == k })
			if j < 0 && slices.ContainsFunc(out, func(s store.MountServer) bool {
				return s.SyncKey == "" && s.Username != "" && serverIdentity(s) == identity && twinKey(identity, s.Username) == key
			}) {
				failed[k] = true // here already, as the first of its address
				continue
			}
			old := store.MountServer{ID: newLocalID("srv-t", i), NeedsLogin: true, Status: "error"}
			if j >= 0 {
				old = out[j]
			}
			s := vfs.FirstLine(old)
			setServerRec(&s, r.syncServerRec)
			s.SyncKey, s.Address = key, ""
			if s.Lines = r.Lines; len(s.Lines) > 1 && j >= 0 {
				s = vfs.KeepLine(s, old)
			}
			s = vfs.NormalizeServer(s)
			if j >= 0 {
				out[j] = s
				continue
			}
			s.LastError = needsLoginText(s)
			out = append(out, s)
		}
		st.Servers = out
	})
	c.refresh()
	return failed
}

func collectTwinLogins(c *syncCtx) (map[string]localItem, bool) {
	return collectLoginsOf(c, func(s store.MountServer) bool { return s.SyncKey != "" })
}

/* ---------- Which is which ---------- */

// settleTwins gives every login of a server its key before this device's
// items are looked at. remote is the account's file (nil between syncs): a
// device that added its own login of a server the account has with another
// one must neither give its login to that server nor lose it.
func (s *accountSync) settleTwins(c *syncCtx, remote map[string]syncSection) {
	groups := map[string][]int{}
	for i, srv := range c.st.Servers {
		if id := serverIdentity(srv); id != "" {
			groups[id] = append(groups[id], i)
		}
	}
	keys := map[string]string{} // server ID → SyncKey, where it changes
	for id, at := range groups {
		if len(at) == 1 && remote == nil {
			continue
		}
		s.settleGroup(c, id, at, remote, keys)
	}
	if len(keys) == 0 {
		return
	}
	_ = c.a.store.Update(func(st *store.State) {
		for i := range st.Servers {
			if k, ok := keys[st.Servers[i].ID]; ok {
				st.Servers[i].SyncKey = k
			}
		}
	})
	c.refresh()
}

func (s *accountSync) settleGroup(c *syncCtx, id string, at []int, remote map[string]syncSection, keys map[string]string) {
	twin := map[int]string{} // the group's SyncKeys as they will be
	for _, i := range at {
		twin[i] = c.st.Servers[i].SyncKey
	}
	taken := func(k string) bool {
		for _, v := range twin {
			if v == k {
				return true
			}
		}
		return false
	}
	name := func(i int) {
		srv := c.st.Servers[i]
		k := twinKey(id, srv.Username)
		if taken(k) || srv.Username == "" {
			k = twinKey(id, srv.Username+"\x00"+srv.ID)
		}
		twin[i] = k
	}
	first := func() int {
		for _, i := range at {
			if twin[i] == "" {
				return i
			}
		}
		return -1
	}
	had := first() >= 0

	known := func(k string) bool {
		r, ok := remote[twinsSection][id+"#"+k]
		return ok && !r.Del
	}
	theirs := "" // the user of the account's first login here
	if r, ok := remote[loginsSection][id]; ok && !r.Del && c.logins != nil {
		if l, err := c.logins.open(id, r.V); err == nil {
			theirs = l.User
		}
	}
	for _, i := range at {
		srv := c.st.Servers[i]
		if srv.SyncKey == "" && srv.Username != "" && !sameUser(srv.Username, theirs) && known(twinKey(id, srv.Username)) && !taken(twinKey(id, srv.Username)) {
			twin[i] = twinKey(id, srv.Username)
		}
	}
	if theirs != "" {
		mine := -1
		for _, i := range at {
			if sameUser(c.st.Servers[i].Username, theirs) && (twin[i] == "" || mine < 0 && !known(twin[i])) {
				mine = i
			}
		}
		// Once in step with the account, another name is a change of the login.
		inStep := s.led.Sections[loginsSection][id].M
		for _, i := range at {
			if twin[i] == "" && i != mine && c.st.Servers[i].Username != "" && (mine >= 0 || !inStep) {
				name(i)
			}
		}
		if mine >= 0 {
			twin[mine] = ""
		}
	}
	if had && first() < 0 && theirs == "" {
		// All of them have a key, the account's first login is none of its
		// twins: the one it doesn't know as a twin is that.
		var left []int
		for _, i := range at {
			if !known(twin[i]) {
				left = append(left, i)
			}
		}
		if len(left) == 1 {
			twin[left[0]] = ""
		}
	}
	for f, i := first(), 0; i < len(at); i++ {
		if twin[at[i]] == "" && at[i] != f {
			name(at[i])
		}
	}

	if had && first() < 0 {
		// The account's own first login comes in as a new server: what this
		// device noted under that key was its own, and isn't removed.
		for _, sec := range s.led.Sections {
			for k := range sec {
				if k == id || strings.HasPrefix(k, id+"|") {
					delete(sec, k)
				}
			}
		}
	}
	for _, i := range at {
		if srv := c.st.Servers[i]; twin[i] != srv.SyncKey {
			keys[srv.ID] = twin[i]
		}
	}
}
