// Written after the source of OpenList v4.2.10, drivers/aliyundrive_open and
// drivers/baidu_netdisk, and of its token service,
// https://github.com/OpenListTeam/OpenList-APIPages.
// https://github.com/OpenListTeam/OpenList, GNU AGPL v3.0: LICENSE in this folder.

package clouddrive

import (
	"context"
	"fmt"
	"net/url"
	"strings"
	"sync"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
)

// oplist is a sign-in that the OpenList team's service (drives.TokenSite) made
// and renews, with the secret of their application. A token to renew with
// works once: a phone and a television have one each.
type oplist struct {
	part, driver string // the drive's place there, and its name for it
	save         func(Secret)

	renewing sync.Mutex // one at a time
	now      sync.Mutex
	access   string
	refresh  string
}

func (o *oplist) set(part, driver string, s Secret, save func(Secret)) {
	o.part, o.driver, o.save = part, driver, save
	o.access, o.refresh = s["access"], s["refresh"]
}

func (o *oplist) token() string {
	o.now.Lock()
	defer o.now.Unlock()
	return o.access
}

// renew gets a new token in place of old, unless somebody has. at is the
// service's address.
func (o *oplist) renew(ctx context.Context, at, old string) error {
	o.renewing.Lock()
	defer o.renewing.Unlock()
	o.now.Lock()
	now, with := o.access, o.refresh
	o.now.Unlock()
	if now != old {
		return nil
	}
	if with == "" {
		return drives.ErrSignIn
	}
	// Not broken off with the request that needed it: the answer is the only
	// copy of the next token.
	ctx, cancel := context.WithTimeout(context.WithoutCancel(ctx), askLimit)
	defer cancel()
	var a struct {
		Access  string `json:"access_token"`
		Refresh string `json:"refresh_token"`
		Text    any    `json:"text"`
	}
	q := url.Values{"refresh_ui": {with}, "server_use": {"true"}, "driver_txt": {o.driver}}
	code, err := getJSON(ctx, client, at+"/"+o.part+"/renewapi?"+q.Encode(), browserAgent, &a)
	if err != nil {
		return err
	}
	if a.Access == "" || a.Refresh == "" {
		text := fmt.Sprint(a.Text)
		for _, w := range []string{"expired", "invalid", "revoked", "used"} {
			if strings.Contains(strings.ToLower(text), w) {
				return drives.ErrSignIn
			}
		}
		return &Fault{Code: code, Message: "the token wasn't renewed"}
	}
	o.now.Lock()
	o.access, o.refresh = a.Access, a.Refresh
	o.now.Unlock()
	if o.save != nil {
		o.save(Secret{"access": a.Access, "refresh": a.Refresh})
	}
	return nil
}
