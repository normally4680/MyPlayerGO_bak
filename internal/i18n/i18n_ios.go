package i18n

// iOS refuses connections to the local network until the user allows them,
// and says no more than "no route to host".
func init() {
	zhCN["vfs.err.unreachable"] = "网络不可达。请检查是否在同一局域网，并在 设置 › 隐私与安全性 › 本地网络 里允许 MyPlayerGO"
	zhTW["vfs.err.unreachable"] = "無法連上網路。請檢查是否在同一個區域網路，並在 設定 › 隱私權與安全性 › 區域網路 裡允許 MyPlayerGO"
	enUS["vfs.err.unreachable"] = "Network unreachable. Check that you are on the same LAN, and allow MyPlayerGO in Settings › Privacy & Security › Local Network"
	// Kinds of cloud drives only the desktop opens, brought by the account.
	zhCN["drive.err.noProgram"] = "这个网盘目前只能在电脑上打开"
	zhTW["drive.err.noProgram"] = "這個雲端硬碟目前只能在電腦上開啟"
	enUS["drive.err.noProgram"] = "This cloud drive opens only on a computer for now"
}
