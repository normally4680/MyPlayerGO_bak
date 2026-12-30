package bangumi

import "unicode"

// Region is where a show was made, as coarse as a calendar needs it.
type Region string

const (
	Japan Region = "jp"
	China Region = "cn"
	West  Region = "west"
	Other Region = "other"
)

// regionTags are the tags of Bangumi that name a country.
var regionTags = map[string]Region{
	"日本": Japan, "日漫": Japan, "日本动画": Japan,
	"中国": China, "国产": China, "国漫": China, "中国大陆": China, "国产动画": China, "香港": China, "中国香港": China, "台湾": China, "中国台湾": China,
	"欧美": West, "美漫": West, "美国": West, "法国": West, "英国": West, "加拿大": West, "德国": West, "意大利": West, "西班牙": West,
	"俄罗斯": West, "丹麦": West, "比利时": West, "爱尔兰": West, "澳大利亚": West, "波兰": West, "瑞典": West, "荷兰": West, "捷克": West,
	"韩国": Other, "韩漫": Other, "泰国": Other, "印度": Other, "马来西亚": Other, "新加坡": Other, "阿根廷": Other, "巴西": Other, "墨西哥": Other,
}

// regionOf reads a show's region from its tags, the site's own (meta) before
// the users'; "" when they don't say. A joint work is where its name is from.
func regionOf(name string, meta, tags []string) Region {
	for _, list := range [][]string{meta, tags} {
		var first Region
		for _, t := range list {
			r := regionTags[t]
			if r == Japan && kana(name) {
				return Japan
			}
			if first == "" {
				first = r
			}
		}
		if first != "" {
			return first
		}
	}
	return ""
}

// RegionByName guesses by the letters of the original name; "" for one that
// could be Chinese or Japanese.
func RegionByName(name string) Region {
	if kana(name) {
		return Japan
	}
	han, latin := false, false
	for _, r := range name {
		switch {
		case unicode.Is(unicode.Hangul, r):
			return Other
		case unicode.Is(unicode.Han, r):
			han = true
		case unicode.IsLetter(r):
			latin = true
		}
	}
	if latin && !han {
		return West
	}
	return ""
}

func kana(s string) bool {
	for _, r := range s {
		if unicode.In(r, unicode.Hiragana, unicode.Katakana) {
			return true
		}
	}
	return false
}
