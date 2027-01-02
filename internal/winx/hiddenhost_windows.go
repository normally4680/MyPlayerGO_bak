//go:build windows

package winx

import (
	"runtime"
	"time"
	"unsafe"
)

var (
	procPeekMessageW                 = user32.NewProc("PeekMessageW")
	procTranslateMessage             = user32.NewProc("TranslateMessage")
	procDispatchMessageW             = user32.NewProc("DispatchMessageW")
	procSetThreadDpiAwarenessContext = user32.NewProc("SetThreadDpiAwarenessContext")
)

// HiddenHost is a window that is never shown, for a program that only draws
// into one it is given. It has a thread of its own.
type HiddenHost struct {
	hwnd uintptr
	stop chan struct{}
	done chan struct{}
}

// NewHiddenHost makes one of that size in pixels.
func NewHiddenHost(w, h int) (*HiddenHost, error) {
	if err := registerClass(); err != nil {
		return nil, err
	}
	v := &HiddenHost{stop: make(chan struct{}), done: make(chan struct{})}
	made := make(chan error)
	go func() {
		runtime.LockOSThread()
		defer runtime.UnlockOSThread()
		defer close(v.done)
		if procSetThreadDpiAwarenessContext.Find() == nil {
			// Real pixels, whatever the program was started as.
			was, _, _ := procSetThreadDpiAwarenessContext.Call(^uintptr(3) /* per monitor, v2 */)
			defer procSetThreadDpiAwarenessContext.Call(was)
		}
		inst, _, _ := procGetModuleHandleW.Call(0)
		hwnd, _, err := procCreateWindowExW.Call(wsExNoActivate, uintptr(unsafe.Pointer(className)), 0,
			0x80000000 /* WS_POPUP, not visible */, 0, 0, uintptr(w), uintptr(h), 0, 0, inst, 0)
		if hwnd == 0 {
			made <- err
			return
		}
		v.hwnd = hwnd
		made <- nil
		defer procDestroyWindow.Call(hwnd)
		var m struct {
			hwnd    uintptr
			message uint32
			wp, lp  uintptr
			time    uint32
			pt      point
			private uint32
		}
		for {
			for {
				if got, _, _ := procPeekMessageW.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0, 1 /* PM_REMOVE */); got == 0 {
					break
				}
				procTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
				procDispatchMessageW.Call(uintptr(unsafe.Pointer(&m)))
			}
			select {
			case <-v.stop:
				return
			case <-time.After(10 * time.Millisecond):
			}
		}
	}()
	if err := <-made; err != nil {
		return nil, err
	}
	return v, nil
}

// HWND is the window's handle.
func (v *HiddenHost) HWND() uintptr { return v.hwnd }

// Close removes the window.
func (v *HiddenHost) Close() {
	close(v.stop)
	<-v.done
}
