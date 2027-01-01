package mpv

import "testing"

// The lengths are in bytes, as mpv counts them.
func TestDolbyFilter(t *testing.T) {
	if got, want := dolbyFilter(`D:\影\mpg-dolby.dll`, `\\.\DISPLAY1`), `@mpgdv:dolbyvision=lib=%20%D:\影\mpg-dolby.dll:display=%12%\\.\DISPLAY1`; got != want {
		t.Errorf("%s, want %s", got, want)
	}
}
