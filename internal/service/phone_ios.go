package service

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/egoist/mygo"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/phonelink"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

/*
 * 用手机设置: the television shows a code, a phone adds servers and signs in to
 * an account there (package phonelink), by a page in its browser or from the
 * iPhone app. What can be done with the remote can still be done with it.
 */

// PhoneNews is what a phone does on the television. Phase: "here" (it has read
// the code), "testing", "added", "failed", "signedIn".
type PhoneNews struct {
	Phase string `json:"phase"`
	// Name of the server or account it is about.
	Name  string `json:"name,omitempty"`
	Error string `json:"error,omitempty"`
	// Check comes with "here" when it is the iPhone app, which shows it too.
	Check string `json:"check,omitempty"`
}

// PhoneNewsEvent: a phone did something.
var PhoneNewsEvent = mygo.NewEvent[PhoneNews]("myplayergo:phone")

var phone struct {
	sync.Mutex
	srv  *phonelink.Server
	name string
}

func (a *AppAPI) phoneServer() (*phonelink.Server, error) {
	if phone.srv != nil && phone.srv.Alive() {
		return phone.srv, nil
	}
	if phone.srv != nil {
		phone.srv.Close()
		phone.srv = nil
	}
	s, err := phonelink.Listen(a.phoneAsks)
	if err != nil {
		return nil, errors.New(i18n.T("svc.err.phoneNoNetwork"))
	}
	phone.srv = s
	return s, nil
}

// phoneAddress opens what open asks for, once more when the server closed
// itself in this moment.
func (a *AppAPI) phoneAddress(open func(*phonelink.Server) string) (string, error) {
	for range 2 {
		s, err := a.phoneServer()
		if err != nil {
			return "", err
		}
		if at := open(s); at != "" {
			return at, nil
		}
		phone.srv = nil
	}
	return "", errors.New(i18n.T("svc.err.phoneNoNetwork"))
}

// PhoneCode is what the television shows.
type PhoneCode struct {
	// Address for any phone's browser; App opens the iPhone app with the same.
	Address string `json:"address"`
	App     string `json:"app"`
}

// HostPhoneOpen begins to wait for a phone. name is what the television is
// called. The same code is given while a phone may still go on with it.
func (a *AppAPI) HostPhoneOpen(name string) (PhoneCode, error) {
	phone.Lock()
	defer phone.Unlock()
	at, err := a.phoneAddress((*phonelink.Server).Setup)
	if err != nil {
		return PhoneCode{}, err
	}
	phone.name = name
	return PhoneCode{Address: at, App: phonelink.AppLink(at, name)}, nil
}

// HostPhoneLeave: the code has left the screen. A phone that has read it may go
// on for some minutes.
func (a *AppAPI) HostPhoneLeave() {
	phone.Lock()
	defer phone.Unlock()
	if phone.srv != nil {
		phone.srv.Leave()
	}
}

// HostPhoneShots is the address of a page with the pictures (*.jpg) in dir, for
// any phone in the home network, as long as the app runs.
func (a *AppAPI) HostPhoneShots(dir string) (string, error) {
	if st, err := os.Stat(dir); err != nil || !st.IsDir() {
		return "", errors.New("no such folder")
	}
	phone.Lock()
	defer phone.Unlock()
	return a.phoneAddress(func(s *phonelink.Server) string { return s.Shots(dir) })
}

/* ---------- What a phone asks for ---------- */

// PhoneServer is one of the television's servers, without its login.
type PhoneServer struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Protocol string `json:"protocol"`
	Address  string `json:"address"`
	Username string `json:"username,omitempty"`
	// NeedsLogin: its login didn't come along, a phone may bring it.
	NeedsLogin bool `json:"needsLogin,omitempty"`
	// CanHold: an account's folder may lie on it.
	CanHold bool `json:"canHold"`
}

// PhoneHello is what the television says of itself.
type PhoneHello struct {
	V       int           `json:"v"`
	Name    string        `json:"name"`
	Lang    string        `json:"lang"`
	Servers []PhoneServer `json:"servers"`
	// Account is the name of the one in use, "" for none.
	Account string `json:"account"`
	Cloud   bool   `json:"cloud"`
	// Has are the IDs of this phone's servers that are there already, and Check
	// the number the television shows: both are put in by HostPhoneRead.
	Has   []string `json:"has"`
	Check string   `json:"check,omitempty"`
}

// phoneV grows when an older app could no longer talk to the television.
const phoneV = 1

// PhoneAdded is how adding a server went.
type PhoneAdded struct {
	OK      bool   `json:"ok"`
	ID      string `json:"id,omitempty"`
	Name    string `json:"name,omitempty"`
	Message string `json:"message,omitempty"`
	Detail  string `json:"detail,omitempty"`
	// Shares to choose from first: nothing was added yet.
	Shares []string `json:"shares,omitempty"`
}

// PhoneFolder is one folder of a server, looked into for accounts.
type PhoneFolder struct {
	Path     string          `json:"path"`
	Folders  []PhonePlace    `json:"folders"`
	Accounts []RemoteAccount `json:"accounts"`
	// Shares: only the shares of the server are here.
	Shares bool `json:"shares"`
}

type PhonePlace struct {
	Name string `json:"name"`
	Path string `json:"path"`
}

// holdsAccounts are the kinds of servers an account can sync through.
var holdsAccounts = map[string]bool{"WebDAV": true, "SMB": true, "SFTP": true, "NFS": true, "FTP": true}

func (a *AppAPI) phoneAsks(ctx context.Context, op string, raw json.RawMessage) (any, error) {
	var in struct {
		Server store.MountServer `json:"server"`
		// Share was chosen: "" among the shares is all of them.
		Chosen   bool       `json:"chosen"`
		ID       string     `json:"id"`
		Path     string     `json:"path"`
		Account  string     `json:"account"`
		Password string     `json:"password"`
		Mode     string     `json:"mode"`
		Give     *PhoneGive `json:"give"`
		// App: the iPhone app asks, not the page.
		App bool `json:"app"`
	}
	if len(raw) > 0 {
		if err := json.Unmarshal(raw, &in); err != nil {
			return nil, err
		}
	}
	switch op {
	case "hello":
		n := PhoneNews{Phase: "here"}
		if in.App {
			phone.Lock()
			if phone.srv != nil {
				n.Check = phone.srv.Check()
			}
			phone.Unlock()
		}
		PhoneNewsEvent.Broadcast(n)
		return a.phoneHello(), nil
	case "add":
		return a.phoneAdd(in.Server, in.Chosen), nil
	case "look":
		return a.phoneLook(in.ID, in.Path)
	case "signin":
		r, err := a.accountSignIn(store.LocalProfile{SyncServerID: in.ID, SyncFolder: in.Path}, in.Account, byPass(in.Password), in.Mode)
		return a.phoneSignedIn(r, err)
	case "give":
		if in.Give == nil {
			return nil, errors.New("nothing given")
		}
		return a.phoneTake(*in.Give, in.Mode), nil
	}
	return nil, fmt.Errorf("unknown %q", op)
}

func (a *AppAPI) phoneHello() PhoneHello {
	st := a.store.Snapshot()
	phone.Lock()
	h := PhoneHello{V: phoneV, Name: phone.name, Lang: st.Settings.Language, Servers: []PhoneServer{}}
	phone.Unlock()
	for _, s := range st.Servers {
		h.Servers = append(h.Servers, PhoneServer{ID: s.ID, Name: s.Name, Protocol: s.Protocol, Address: s.Address, Username: s.Username, NeedsLogin: s.NeedsLogin, CanHold: holdsAccounts[s.Protocol] && !vfs.IsDrive(s)})
	}
	if p, ok := a.activeProfile(); ok && st.Settings.AccountEnabled {
		h.Account, h.Cloud = p.Name, p.SyncEnabled
	}
	return h
}

// phoneAdd tests a server and keeps it when it lets us in, as the form on the
// television does.
func (a *AppAPI) phoneAdd(srv store.MountServer, chosen bool) PhoneAdded {
	srv = phoneTidy(srv)
	fail := func(m, d string) PhoneAdded {
		PhoneNewsEvent.Broadcast(PhoneNews{Phase: "failed", Name: srv.Name, Error: m})
		return PhoneAdded{Message: m, Detail: d}
	}
	if srv.Host == "" || vfs.IsDrive(srv) || srv.Protocol == "" {
		return fail(i18n.T("svc.err.phoneNoAddress"), "")
	}
	if srv.Name == "" {
		srv.Name = srv.Host
	}
	PhoneNewsEvent.Broadcast(PhoneNews{Phase: "testing", Name: srv.Name})
	r := vfs.TestServer(vfs.NormalizeServer(srv))
	if !r.OK {
		return fail(r.Message, r.Detail)
	}
	if srv.HostKey == "" {
		srv.HostKey = r.HostKey
	}
	if srv.Protocol == "SMB" && strings.Trim(srv.Path, "/ ") == "" && !chosen && len(r.Shares) > 0 {
		if len(r.Shares) > 1 {
			return PhoneAdded{Shares: r.Shares}
		}
		srv.Path = "/" + r.Shares[0]
	}
	kept, err := a.phoneKeep(srv)
	if err != nil {
		return fail(errText(err), "")
	}
	PhoneNewsEvent.Broadcast(PhoneNews{Phase: "added", Name: kept.Name})
	return PhoneAdded{OK: true, ID: kept.ID, Name: kept.Name}
}

// phoneTidy takes a whole address in the host's place apart.
func phoneTidy(s store.MountServer) store.MountServer {
	s.Host = strings.TrimSpace(s.Host)
	if strings.ContainsAny(s.Host, `:/\`) {
		says := strings.Contains(s.Host, "://")
		scheme, host, port, path := vfs.ParseAddress(s.Protocol, s.Host)
		if host != "" {
			s.Host = host
			if port > 0 {
				s.Port = port
			}
			if path != "" {
				s.Path = path
			}
			if says && scheme != "" {
				s.Scheme = scheme
			}
		}
	}
	s.Name = strings.TrimSpace(s.Name)
	return s
}

// phoneKeep saves a server; one that is there already gets the new login.
func (a *AppAPI) phoneKeep(s store.MountServer) (store.MountServer, error) {
	s = vfs.NormalizeServer(s)
	s.ID, s.Pinned = "", true
	for _, o := range a.store.Snapshot().Servers {
		if o.Protocol == s.Protocol && strings.EqualFold(o.Address, s.Address) && (o.Username == s.Username || o.NeedsLogin) {
			name := o.Name
			keep := o
			keep.Username, keep.Password, keep.PrivateKey, keep.KeyPassphrase = s.Username, s.Password, s.PrivateKey, s.KeyPassphrase
			keep.SkipTLSVerify, keep.HostKey, keep.UserAgent = s.SkipTLSVerify, s.HostKey, s.UserAgent
			keep.Name = name
			return a.UpsertServer(keep)
		}
	}
	return a.UpsertServer(s)
}

func (a *AppAPI) phoneLook(id, path string) (PhoneFolder, error) {
	if path == "" {
		path = "/"
	}
	out := PhoneFolder{Path: path, Folders: []PhonePlace{}, Accounts: []RemoteAccount{}}
	l, err := a.ListDirectory(id, path)
	if err != nil {
		return out, err
	}
	for _, e := range l.Entries {
		if e.Media == nil && (e.Kind == "folder" || e.Kind == "share") {
			out.Folders = append(out.Folders, PhonePlace{Name: e.Name, Path: e.Path})
			out.Shares = out.Shares || e.Kind == "share"
		}
	}
	if out.Shares {
		return out, nil
	}
	found, err := a.AccountListRemote(store.LocalProfile{SyncServerID: id, SyncFolder: path})
	if err != nil {
		return out, err
	}
	out.Accounts = found
	return out, nil
}

// PhoneSignedIn is how signing in went. Ask: this television has records of its
// own; the phone asks whether they join ("merge") or the account is added
// beside them ("new").
type PhoneSignedIn struct {
	Name string `json:"name"`
	Ask  bool   `json:"ask,omitempty"`
}

func (a *AppAPI) phoneSignedIn(r SignInResult, err error) (PhoneSignedIn, error) {
	if err != nil {
		PhoneNewsEvent.Broadcast(PhoneNews{Phase: "failed", Error: errText(err)})
		return PhoneSignedIn{}, errors.New(errText(err))
	}
	if r.Ask {
		return PhoneSignedIn{Ask: true}, nil
	}
	p, _ := a.activeProfile()
	PhoneNewsEvent.Broadcast(PhoneNews{Phase: "signedIn", Name: p.Name})
	return PhoneSignedIn{Name: p.Name}, nil
}

/* ---------- From the iPhone app ---------- */

// PhoneGive is what the app sends at once: servers with their logins, and the
// account the phone is signed in to, which needs no password typed again.
type PhoneGive struct {
	Servers []store.MountServer `json:"servers,omitempty"`
	Account *PhoneAccount       `json:"account,omitempty"`
}

type PhoneAccount struct {
	ID   string `json:"id"`
	Name string `json:"name"`
	// Where its folder is: on a server (Server and the folder in At), or a
	// WebDAV address in At.
	Server *store.MountServer `json:"server,omitempty"`
	At     store.LocalProfile `json:"at"`
	// Key opens its logins; "" when it has no 账户密码.
	Key string `json:"key,omitempty"`
}

// PhoneGiven is what became of it.
type PhoneGiven struct {
	Added    []string       `json:"added"`
	Failed   []PhoneFailure `json:"failed"`
	SignedIn string         `json:"signedIn,omitempty"`
	// Ask as in PhoneSignedIn: nothing of the account and no server was taken
	// yet; the phone gives the same again with a mode.
	Ask bool `json:"ask,omitempty"`
}

type PhoneFailure struct {
	// Index among the servers that were given, -1 for the account.
	Index int    `json:"index"`
	Name  string `json:"name"`
	Error string `json:"error"`
}

func (a *AppAPI) phoneTake(g PhoneGive, mode string) PhoneGiven {
	out := PhoneGiven{Added: []string{}, Failed: []PhoneFailure{}}
	// The account first: the servers then belong to it.
	if g.Account != nil {
		r, err := a.phoneJoin(*g.Account, mode)
		if err != nil {
			out.Failed = append(out.Failed, PhoneFailure{Index: -1, Name: g.Account.Name, Error: err.Error()})
		} else if r.Ask {
			out.Ask = true
			return out
		} else {
			out.SignedIn = r.Name
		}
	}
	// Side by side: one that doesn't answer keeps nobody waiting.
	type done struct {
		name string
		r    PhoneAdded
	}
	all := make([]done, len(g.Servers))
	var wg sync.WaitGroup
	for i, s := range g.Servers {
		wg.Add(1)
		go func() {
			defer wg.Done()
			all[i] = done{s.Name, a.phoneAdd(s, true)}
		}()
	}
	wg.Wait()
	for i, d := range all {
		if d.r.OK {
			out.Added = append(out.Added, d.r.Name)
		} else {
			out.Failed = append(out.Failed, PhoneFailure{Index: i, Name: d.name, Error: d.r.Message})
		}
	}
	return out
}

func (a *AppAPI) phoneJoin(g PhoneAccount, mode string) (PhoneSignedIn, error) {
	loc := cloudLocation(g.At)
	if g.Server != nil {
		srv, err := a.phoneKeep(*g.Server)
		if err != nil {
			return PhoneSignedIn{}, err
		}
		loc = store.LocalProfile{SyncServerID: srv.ID, SyncFolder: g.At.SyncFolder}
	}
	r, err := a.accountSignIn(loc, g.ID, func(h *loginHeader) ([]byte, error) {
		master, err := base64.RawStdEncoding.DecodeString(g.Key)
		if err != nil || len(master) != 32 || !h.opens(master) {
			return nil, errors.New(i18n.T("svc.err.loginsPassWrong"))
		}
		return master, nil
	}, mode)
	return a.phoneSignedIn(r, err)
}

// HostPhoneRead asks the television whose code was read what it is and has.
func (a *AppAPI) HostPhoneRead(code string) (PhoneHello, error) {
	var h PhoneHello
	if err := phoneTell(code, 10*time.Second, "hello", map[string]any{"app": true}, &h); err != nil {
		return PhoneHello{}, err
	}
	if h.V > phoneV {
		return PhoneHello{}, errors.New(i18n.T("svc.err.phoneNewer"))
	}
	// From the key that was read, never from the answer.
	if tv, err := phonelink.Read(code); err == nil {
		h.Check = tv.Check()
	}
	h.Has = []string{}
	for _, s := range a.store.Snapshot().Servers {
		for _, o := range h.Servers {
			if o.Protocol == s.Protocol && strings.EqualFold(o.Address, s.Address) && o.Username == s.Username && !o.NeedsLogin {
				h.Has = append(h.Has, s.ID)
				break
			}
		}
	}
	return h, nil
}

// HostPhoneGive sends servers of this phone (by their IDs) and, withAccount,
// the cloud account in use. mode as in PhoneSignedIn, "" at first.
func (a *AppAPI) HostPhoneGive(code string, servers []string, withAccount bool, mode string) (PhoneGiven, error) {
	g, err := a.phoneGive(servers, withAccount)
	if err != nil {
		return PhoneGiven{}, err
	}
	var out PhoneGiven
	return out, phoneTell(code, 2*time.Minute, "give", map[string]any{"give": g, "mode": mode}, &out)
}

func (a *AppAPI) phoneGive(servers []string, withAccount bool) (PhoneGive, error) {
	var g PhoneGive
	for _, id := range servers {
		s, ok := a.serverByID(id)
		// A cloud drive's sign-in isn't in its server: the television shows its code.
		if !ok || vfs.IsDrive(s) {
			continue
		}
		s.ID, s.SyncKey, s.LastError = "", "", ""
		g.Servers = append(g.Servers, s)
	}
	if !withAccount {
		return g, nil
	}
	p, ok := a.activeProfile()
	if !ok || !p.SyncEnabled || !hasSyncLocation(p) || p.SyncID == "" {
		return g, errors.New(i18n.T("svc.err.syncNotConfigured"))
	}
	acc := &PhoneAccount{ID: p.SyncID, Name: p.Name, At: cloudLocation(p), Key: a.readLoginKeyFile().Key}
	if p.SyncServerID != "" {
		s, ok := a.serverByID(p.SyncServerID)
		if !ok {
			return g, errors.New(i18n.T("svc.err.serverNotFound"))
		}
		s.ID, s.SyncKey, s.LastError = "", "", ""
		acc.Server, acc.At.SyncServerID = &s, ""
	}
	g.Account = acc
	return g, nil
}

func phoneTell(code string, patience time.Duration, op string, in, out any) error {
	tv, err := phonelink.Read(code)
	if err != nil {
		return errors.New(i18n.T("svc.err.phoneBadCode"))
	}
	ctx, cancel := context.WithTimeout(context.Background(), patience)
	defer cancel()
	if err := tv.Ask(ctx, op, in, out); errors.Is(err, phonelink.ErrGone) {
		return errors.New(i18n.T("svc.err.phoneGone"))
	} else if errors.Is(err, phonelink.ErrSilent) {
		return errors.New(i18n.T("svc.err.phoneSilent"))
	} else if err != nil {
		return errors.New(errText(err))
	}
	return nil
}
