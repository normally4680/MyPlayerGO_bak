package service

import (
	"context"
	"errors"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

// HostQuickConnect asks a Jellyfin server for a code of its Quick Connect.
// An empty Code: the server has it switched off.
func (a *AppAPI) HostQuickConnect(srv store.MountServer) (vfs.QuickConnect, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	q, err := vfs.QuickConnectStart(ctx, srv)
	if errors.Is(err, vfs.ErrNoQuickConnect) {
		return vfs.QuickConnect{}, nil
	}
	return q, err
}

// HostQuickConnectState is how a code stands. Token: what to sign in with,
// once it was allowed. Gone: it ran out, another has to be asked for.
type HostQuickConnectState struct {
	Token string `json:"token"`
	Gone  bool   `json:"gone"`
}

// HostQuickConnectCheck asks whether the code was allowed.
func (a *AppAPI) HostQuickConnectCheck(srv store.MountServer, secret string) (HostQuickConnectState, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	token, err := vfs.QuickConnectCheck(ctx, srv, secret)
	if errors.Is(err, vfs.ErrNoQuickConnect) {
		return HostQuickConnectState{Gone: true}, nil
	}
	return HostQuickConnectState{Token: token}, err
}
