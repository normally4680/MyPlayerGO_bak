package scrape

import "slices"

// First has key looked up next when it is waiting, and says whether it is
// waiting or being looked up: the user has the file's page open.
func (sc *Scraper) First(key string) bool {
	sc.mu.Lock()
	defer sc.mu.Unlock()
	if _, ok := sc.q.active[key]; ok {
		return true
	}
	i := slices.IndexFunc(sc.q.jobs, func(j *queued) bool { return j.Key == key })
	if i < 0 {
		return false
	}
	it := sc.q.jobs[i]
	copy(sc.q.jobs[1:i+1], sc.q.jobs[:i])
	sc.q.jobs[0] = it
	return true
}
