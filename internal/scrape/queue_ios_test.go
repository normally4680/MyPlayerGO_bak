package scrape

import "testing"

// A file whose page is open is matched before those that came earlier.
func TestFirst(t *testing.T) {
	sc := New(NewStore(t.TempDir()), func() Config { return Config{} })
	for _, k := range []string{"a", "b", "c"} {
		sc.q.jobs = append(sc.q.jobs, &queued{Job: Job{Key: k}})
	}
	sc.q.active = map[string]*queued{"now": {}}
	if !sc.First("c") || !sc.First("now") || sc.First("gone") {
		t.Fatal("who waits")
	}
	got := ""
	for _, j := range sc.q.jobs {
		got += j.Key
	}
	if got != "cab" {
		t.Fatalf("order %q", got)
	}
}
