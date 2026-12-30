package service

import "github.com/WhiteBr1ck/MyPlayerGO/internal/store"

// HostOnlineLab sends what is asked of Trakt and Bangumi to pretended
// services on this computer: tests of the app, see ios/testlab/cmd/onlinelab.
func HostOnlineLab(a *AppAPI, base string) {
	t, b := a.trakt(), a.bgm()
	t.cl.API, t.cl.Auth = base+"/trakt", base+"/trakt"
	b.cl.API = base + "/bangumi"
	_ = a.store.Update(func(st *store.State) {
		st.Settings.BangumiAPIURL, st.Settings.BangumiImageURL = base+"/bangumi", base+"/pictures"
	})
}
