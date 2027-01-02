package bangumi

import (
	"bytes"
	"compress/gzip"
	"testing"
)

func TestTable(t *testing.T) {
	ts := &Tables{Dir: t.TempDir()}
	tb := ts.Get()
	if len(tb.films) < 1500 || len(tb.shows) < 4000 {
		t.Fatalf("%d films, %d seasons", len(tb.films), len(tb.shows))
	}
	// 葬送のフリーレン: TMDB has the second season's episodes in the first.
	for _, c := range [][5]int{{209867, 1, 1, 400602, 1}, {209867, 1, 28, 400602, 28}, {209867, 1, 29, 515759, 1}, {209867, 1, 31, 515759, 3}, {209867, 7, 1, 0, 0}, {1396, 1, 1, 0, 0}} {
		if s, n := tb.Show(c[0], c[1], c[2]); s != c[3] || n != c[4] {
			t.Errorf("%v: %d, %d", c, s, n)
		}
	}
	two, err := readTable(gz(`[[1,1,1,10],[1,1,1,11],[1,1,13,12],[5,0,0,50],[6,0,0,60],[6,0,0,61]]`))
	if err != nil {
		t.Fatal(err)
	}
	if s, _ := two.Show(1, 1, 5); s != 0 {
		t.Errorf("two begin there, but %d", s)
	}
	if s, n := two.Show(1, 1, 14); s != 12 || n != 2 {
		t.Errorf("%d, %d", s, n)
	}
	if two.Film(5) != 50 || two.Film(6) != 0 || two.Film(7) != 0 {
		t.Errorf("films %v", two.films)
	}
}

func TestFind(t *testing.T) {
	for _, tc := range []struct {
		name         string
		eps          []Episode
		n, find, nth int
	}{
		{"local", []Episode{{Ep: 1, Sort: 29}, {Ep: 2, Sort: 30}}, 2, 1, 1},
		{"cumulative", []Episode{{Ep: 1, Sort: 29}, {Ep: 2, Sort: 30}}, 29, 0, -1},
		{"prefer local", []Episode{{Ep: 1, Sort: 2}, {Ep: 2, Sort: 3}}, 2, 1, 1},
		{"special only", []Episode{{Type: 1, Ep: 1, Sort: 1}}, 1, -1, -1},
		{"special alongside regular", []Episode{{Type: 1, Ep: 1}, {Ep: 1}}, 1, 1, 1},
		{"no number", []Episode{{}, {}}, 1, -1, -1},
		{"invalid request", []Episode{{}}, 0, -1, -1},
		{"duplicate ep", []Episode{{Ep: 5, Sort: 5}, {Ep: 5, Sort: 6}}, 5, -1, -1},
		{"duplicate sort", []Episode{{Sort: 2}, {Sort: 2}}, 2, -1, -1},
		{"offset sort", []Episode{{Sort: 2}, {Sort: 3}, {Sort: 4}, {Sort: 5}, {Sort: 6}}, 5, 3, 3},
		{"missing local", []Episode{{Ep: 1, Sort: 1}, {Sort: 2}}, 2, 1, -1},
	} {
		if got := Find(tc.eps, tc.n); got != tc.find {
			t.Errorf("%s: Find = %d, want %d", tc.name, got, tc.find)
		}
		if got := Nth(tc.eps, tc.n); got != tc.nth {
			t.Errorf("%s: Nth = %d, want %d", tc.name, got, tc.nth)
		}
	}
}

func gz(s string) []byte {
	var b bytes.Buffer
	z := gzip.NewWriter(&b)
	_, _ = z.Write([]byte(s))
	_ = z.Close()
	return b.Bytes()
}
