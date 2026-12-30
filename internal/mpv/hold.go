package mpv

// held is what a key held down changed (Hold), to be put back.
type held struct {
	on      bool
	speed   float64
	paused  bool
	reverse bool
}

// Hold plays at speed while a key is held: forward (dir 1), backward (-1);
// 0 puts back what was before. A paused film plays meanwhile and is paused
// again.
func (c *Controller) Hold(dir int, speed float64) error {
	c.holdMu.Lock()
	defer c.holdMu.Unlock()
	if dir == 0 || !(speed >= minSpeed && speed <= maxSpeed) {
		return c.endHold()
	}
	if !c.held.on {
		c.mu.Lock()
		s := c.snap
		ok := s.Running && !s.Loading && !s.Live && !s.Image && !c.currentReq.BlurayMenu
		c.mu.Unlock()
		if !ok {
			return nil
		}
		c.held = held{on: true, speed: s.Speed, paused: !s.Playing, reverse: s.Reverse}
	}
	if err := c.SetReverse(dir < 0); err != nil {
		return err
	}
	if err := c.SetSpeed(speed); err != nil {
		return err
	}
	return c.SetPause(false)
}

func (c *Controller) endHold() error {
	h := c.held
	if !h.on {
		return nil
	}
	c.held = held{}
	c.mu.Lock()
	s := c.snap
	c.mu.Unlock()
	if !s.Running {
		return nil
	}
	if s.Reverse != h.reverse {
		_ = c.SetReverse(h.reverse)
	}
	if h.speed <= 0 {
		h.speed = 1
	}
	err := c.SetSpeed(h.speed)
	if s.EOF && s.Reverse {
		// Back at the film's start mpv has stopped: it goes on from there.
		_ = c.Seek(0, false)
	}
	_ = c.SetPause(h.paused)
	return err
}
