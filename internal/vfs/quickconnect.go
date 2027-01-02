//go:build ios || hosttest

package vfs

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
)

// Jellyfin's Quick Connect: the server gives a code, somebody who is signed
// in elsewhere types it in there, and this app has a token without a
// password. It is kept where an API key is (no name, the token as password).

// ErrNoQuickConnect: the server has it switched off, or is too old for it.
var ErrNoQuickConnect = errors.New("quick connect is off")

// QuickConnect is a sign-in that waits to be allowed. Secret is what the
// server knows it by.
type QuickConnect struct {
	Code   string `json:"code"`
	Secret string `json:"secret"`
}

func quickAsk(ctx context.Context, srv store.MountServer, method, path string, in, out any) error {
	var body io.Reader
	if in != nil {
		b, err := json.Marshal(in)
		if err != nil {
			return err
		}
		body = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, mbBase(srv)+path, body)
	if err != nil {
		return userErr(i18n.T("vfs.err.badAddress"), err)
	}
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Header.Set("Authorization", mbAuthHeader)
	req.Header.Set("X-Emby-Authorization", mbAuthHeader)
	resp, err := clientFor(srv).Do(req)
	if err != nil {
		return Humanize(err, EndpointOf(srv).Port)
	}
	defer resp.Body.Close()
	switch {
	case resp.StatusCode == http.StatusUnauthorized, resp.StatusCode == http.StatusNotFound:
		return ErrNoQuickConnect
	case resp.StatusCode == http.StatusForbidden:
		return refusedErr(resp)
	case resp.StatusCode >= 400:
		return httpStatusErr(resp.StatusCode, srv.Protocol)
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(out); err != nil {
		return userErr(i18n.T("vfs.err.badLoginData"), err)
	}
	return nil
}

// QuickConnectStart asks for a code.
func QuickConnectStart(ctx context.Context, srv store.MountServer) (QuickConnect, error) {
	var a struct{ Code, Secret string }
	if err := quickAsk(ctx, srv, http.MethodPost, "/QuickConnect/Initiate", nil, &a); err != nil {
		return QuickConnect{}, err
	}
	if a.Code == "" || a.Secret == "" {
		return QuickConnect{}, ErrNoQuickConnect
	}
	return QuickConnect{Code: a.Code, Secret: a.Secret}, nil
}

// QuickConnectCheck is the token once the code was allowed, "" until then.
// ErrNoQuickConnect: the server doesn't know the code any more.
func QuickConnectCheck(ctx context.Context, srv store.MountServer, secret string) (string, error) {
	var a struct{ Authenticated bool }
	if err := quickAsk(ctx, srv, http.MethodGet, "/QuickConnect/Connect?secret="+url.QueryEscape(secret), nil, &a); err != nil || !a.Authenticated {
		return "", err
	}
	var s struct{ AccessToken string }
	if err := quickAsk(ctx, srv, http.MethodPost, "/Users/AuthenticateWithQuickConnect", map[string]string{"Secret": secret}, &s); err != nil {
		return "", err
	}
	return s.AccessToken, nil
}
