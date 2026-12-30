package store

import "testing"

// The library window saves all settings, with an old copy of what the player
// changed since.
func TestKeepPlayerOwn(t *testing.T) {
	now := SoftwareSettings{DanmakuServer: "http://nas:9321/token", DanmakuOff: true, SpeechLang: "ja", AudioChannels: "5.1", AudioExclusive: true, PlayerSpeed: 1.5}
	now.Danmaku.Size = 120
	old := SoftwareSettings{Theme: "dark", RememberSpeed: true, PlayerSpeed: 2}
	old.KeepPlayerOwn(now)
	if old.DanmakuServer != now.DanmakuServer || !old.DanmakuOff || old.Danmaku.Size != 120 || old.SpeechLang != "ja" || old.AudioChannels != "5.1" || !old.AudioExclusive || old.PlayerSpeed != 1.5 || !old.RememberSpeed || old.Theme != "dark" {
		t.Errorf("%+v", old)
	}
}
