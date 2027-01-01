//go:build windows

package winx

import (
	"unsafe"

	"golang.org/x/sys/windows"
)

var procGetPackagesByFamily = windows.NewLazySystemDLL("kernel32.dll").NewProc("GetPackagesByPackageFamily")

// DolbyExtension reports whether Windows has the Dolby Vision Extensions of
// the Microsoft Store.
func DolbyExtension() bool {
	if procGetPackagesByFamily.Find() != nil {
		return false
	}
	name, _ := windows.UTF16PtrFromString("DolbyLaboratories.DolbyVisionAccess_rz1tebttyb220")
	var n, size uint32
	procGetPackagesByFamily.Call(uintptr(unsafe.Pointer(name)), uintptr(unsafe.Pointer(&n)), 0, uintptr(unsafe.Pointer(&size)), 0)
	return n > 0
}

// WindowMonitor is the name of the display most of the window lies on
// (\\.\DISPLAY1), "" when Windows doesn't say.
func WindowMonitor(hwnd uintptr) string {
	mi := monitorInfo(hwnd)
	if mi == nil {
		return ""
	}
	return windows.UTF16ToString(mi.device[:])
}
