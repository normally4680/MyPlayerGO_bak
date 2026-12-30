package service

import "runtime"

// nfoNever: a phone writes nothing next to the films, also when the
// configuration of a PC that does (Settings.SaveNfo) is taken over.
const nfoNever = runtime.GOOS == "ios"
