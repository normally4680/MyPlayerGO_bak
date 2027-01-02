//go:build !windows

package mpv

import "github.com/WhiteBr1ck/MyPlayerGO/internal/nscale"

// compileNScale is for Windows: elsewhere the player compiles for itself.
func (c *Controller) compileNScale(nscale.Plan, string, nscalePicture, string) {}
