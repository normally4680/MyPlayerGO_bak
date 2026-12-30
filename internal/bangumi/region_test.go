package bangumi

import "testing"

func TestRegion(t *testing.T) {
	for _, c := range []struct {
		name       string
		meta, tags []string
		want       Region
	}{
		{"薬屋のひとりごと", []string{"TV", "日本"}, nil, Japan},
		{"大理寺日志 第三季", []string{"漫画改", "中国", "WEB"}, []string{"国产"}, China},
		{"Kiff", []string{"TV", "美国"}, nil, West},
		{"Avatar", nil, []string{"战斗", "2026", "美国"}, West},
		{"Electro Andes", []string{"WEB"}, []string{"阿根廷", "动画片"}, Other},
		{"羅小黒戦記 ぼくが選ぶ未来", []string{"中国", "日本"}, nil, Japan},
		{"罗小黑战记", []string{"中国", "日本"}, nil, China},
		{"デジモン", []string{"TV"}, []string{"短片"}, ""},
	} {
		if got := regionOf(c.name, c.meta, c.tags); got != c.want {
			t.Errorf("%s: %q, want %q", c.name, got, c.want)
		}
	}
	for name, want := range map[string]Region{"名探偵コナン": Japan, "牧神记": "", "The Marsupilamis": West, "나 혼자만": Other, "PSYREN -決戦-": ""} {
		if got := RegionByName(name); got != want {
			t.Errorf("%s: %q, want %q", name, got, want)
		}
	}
}
