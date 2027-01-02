package service

import (
	"time"

	"github.com/egoist/mygo"
)

// The player window has a shadow around its page (winx.RoundWindow), which
// mygo's Bounds has in it and SetBounds hasn't: each new size was larger by
// it. The page's own bounds are what SetBounds takes.
//
// The window manager answers later. Until the window has its new size and
// keeps it, there is nothing to work out another from, or to tell the page.
func init() {
	sizeBounds = pageBounds
	sizeSetBounds = func(w *mygo.Window, r mygo.Rectangle) {
		if was := pageBounds(w); was.Width != r.Width || was.Height != r.Height {
			mygo.RunOnMain(func() {
				// mygo takes the smallest size for one without the shadow, and
				// would make a small window larger by it.
				w.SetMinimumSize(playerMinW, playerMinH)
				w.SetBounds(r)
				playerSmallest(w)
			})
			sizeSettled(w, was)
		}
	}
	sizeUnmaximize = func(w *mygo.Window) {
		was := pageBounds(w)
		w.Unmaximize()
		sizeSettled(w, was)
	}
}

// sizeSettled waits, a second at most, until a window's page has other bounds
// than it had and they stay.
func sizeSettled(w *mygo.Window, was mygo.Rectangle) {
	last, same := was, 0
	for range 25 {
		time.Sleep(40 * time.Millisecond)
		if now := pageBounds(w); now == was || now != last {
			last, same = now, 0
		} else if same++; same == 3 {
			return
		}
	}
}
