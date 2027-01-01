//go:build !windows

package winx

// WindowDisplay is Windows-only.
func WindowDisplay(uintptr) *Display { return nil }

// WindowMonitor is Windows-only.
func WindowMonitor(uintptr) string { return "" }

// DolbyExtension is Windows-only.
func DolbyExtension() bool { return false }

// WindowRefresh is Windows-only.
func WindowRefresh(uintptr) int { return 0 }

// OnNetwork is Windows-only: elsewhere a mounted share looks like a folder.
func OnNetwork(string) bool { return false }

// NameMediaControls is Windows-only.
func NameMediaControls() {}

// GrowWindow is Windows-only: elsewhere bounds are whole pixels.
func GrowWindow(uintptr, int, int) {}
