package mpv

import "testing"

// Ordinary files whose names have the words VR films use.
func TestDetectVrLeavesFilmsAlone(t *testing.T) {
	for _, c := range []struct {
		w, h  int
		title string
		path  string
	}{
		{1920, 1080, "", `D:\Anime\[Group] Naruto Shippuden - 180 [1080p].mkv`},
		{1920, 1080, "One Piece 360", `smb://nas/Anime/One Piece 360.mkv`},
		{1920, 1080, "", `D:\Anime\One Piece - 360 [BT][1080p].mkv`},
		{3840, 1920, "", `D:\剧集\某剧 第180集.mp4`},
		{1920, 800, "Dune", `http://192.168.1.180:8096/Videos/abc/stream?static=true`},
		{3840, 1920, "Dune", `http://192.168.1.180:8096/Videos/abc/stream?static=true`},
		{3840, 1920, "Film", `http://192.168.1.180/library/parts/360/17/file.mkv?X-Plex-Token=vr`},
		{3840, 1920, "Dune", `smb://192.168.1.180/movies/Dune.mkv`},
		{3840, 1920, "Dune", `\\192.168.1.180\movies\Dune.mkv`},
		{3840, 1920, "Dune", `http://user:pw@nas-360:360/dav/movies/Dune.mkv?w=360`},
		{3840, 1920, "http://192.168.1.180/movies/Dune.mkv", `http://192.168.1.180/movies/Dune.mkv`},
		{1920, 800, "Dune", `D:\360安全浏览器下载\Dune.mkv`},
		{3840, 1920, "Dune", `D:\360安全浏览器下载\Dune.mkv`},
		{3840, 1920, "Dune", `D:\360Downloads\Dune.mkv`},
		{3840, 1920, "Dune", `D:\360\Dune.mkv`},
		{1080, 2160, "", `D:\Phone\VID_0001.mp4`},
		{1080, 2160, "", `D:\Phone\360 view.mp4`},
		{1080, 2160, "", `D:\VR\VID_0001.mp4`},
		{1080, 1080, "", `D:\Phone\fromage ou dessert.mp4`},
		{3840, 1920, "", `D:\Films\Film.2023.2160p.mkv`},
		{1920, 960, "", `D:\Films\Film.2023.2D.1080p.mkv`},
		{3840, 1920, "", `D:\Films\Film.2023.2D.Mono.2160p.mkv`},
		{3840, 1920, "", `D:\Films\24 lr.mkv`},
		{3840, 1920, "", `D:\Films\Film.3D.HSBS.2160p.mkv`},
		{1920, 1080, "Avatar 3D", `D:\3D\Avatar.3D.HSBS.mkv`},
		{3840, 1080, "", `D:\3D\Avatar.3D.FSBS.mkv`},
		{1920, 1080, "", `D:\VR\making-of.mkv`},
		{1440, 1080, "", `D:\TV\VR.Troopers.S01E01.mkv`},
		{1920, 1080, "Cylinder", `D:\Films\Cylinder.mkv`},
		{1920, 1080, "Fisheye", `D:\Films\Fisheye.2020.mkv`},
		{1920, 1080, "", `D:\Music videos\Album (EAC).mkv`},
	} {
		if m := DetectVrFormat(c.w, c.h, c.title, "", c.path, nil, false, 100); m.Enabled {
			t.Errorf("%dx%d %q %s: %s %s by %s", c.w, c.h, c.title, c.path, m.Geometry, m.Stereo, m.Source)
		}
	}
}

func TestDetectVrNames(t *testing.T) {
	for _, c := range []struct {
		w, h         int
		path         string
		geom, stereo string
		eye          string
		lens         float64
	}{
		{5760, 2880, `D:\a\Clip_180_LR.mp4`, "180", "sbs", "left", 180},
		{3840, 2160, `D:\a\Clip_180_LR.mp4`, "180", "sbs", "left", 180},
		{5760, 2880, `D:\a\Clip_LR_180.mp4`, "180", "sbs", "left", 180},
		{5760, 2880, `D:\a\Clip_180_RL.mp4`, "180", "sbs", "right", 180},
		{7680, 3840, `D:\a\Clip_180x180_3dh.mp4`, "180", "sbs", "left", 180},
		{7680, 3840, `D:\a\Clip_180sbs.mp4`, "180", "sbs", "left", 180},
		{4096, 4096, `D:\a\Clip_360_TB.mp4`, "360", "tb", "left", 180},
		{1920, 1080, `D:\a\Clip_360_TB.mp4`, "360", "tb", "left", 180},
		{4096, 4096, `D:\a\Clip_360_BT.mp4`, "360", "tb", "right", 180},
		{3840, 1920, `D:\a\Clip_360.mp4`, "360", "mono", "left", 180},
		{4096, 4096, `D:\a\Clip 360 3D.mp4`, "360", "tb", "left", 180},
		{3840, 1920, `D:\a\Rollercoaster 360x180.mp4`, "360", "mono", "left", 180},
		{5760, 2880, `D:\a\Clip VR180.mp4`, "180", "sbs", "left", 180},
		{1920, 1080, `D:\a\Rollercoaster VR 360.mp4`, "360", "mono", "left", 180},
		{5760, 2880, `D:\a\[VR] Clip.mp4`, "180", "sbs", "left", 180},
		{3840, 2160, `D:\a\【VR】Clip.mp4`, "180", "sbs", "left", 180},
		{1080, 2160, `D:\a\[VR] Clip.mp4`, "360", "tb", "left", 180},
		{5760, 2880, `D:\a\Clip_MKX200.mp4`, "fisheye", "sbs", "left", 200},
		{5760, 2880, `D:\a\Clip_FISHEYE190_alpha.mp4`, "fisheye", "sbs", "left", 190},
		{5760, 2880, `D:\a\Clip_VRCA220_TB.mp4`, "fisheye", "sbs", "left", 220},
		{5760, 2880, `D:\a\Clip_SBS_8K.mp4`, "180", "sbs", "left", 180},
		{5760, 2880, `smb://192.168.1.10/VR/Clip.mp4`, "180", "sbs", "left", 180},
		{5760, 2880, `D:\VR\SBS\Clip.mp4`, "180", "sbs", "left", 180},
		{3840, 1920, `D:\VR360\Clip.mp4`, "360", "mono", "left", 180},
		{5760, 2880, `http://nas:5005/dav/VR%20films/Clip%20180%20LR.mp4?x=1`, "180", "sbs", "left", 180},
		{7680, 1920, `D:\a\plain.mp4`, "360", "sbs", "left", 180},
		{3840, 2560, `D:\a\Clip_EAC360.mp4`, "eac", "mono", "left", 180},
	} {
		m := DetectVrFormat(c.w, c.h, "", "", c.path, nil, false, 100)
		if !m.Enabled || !m.Detected || m.Geometry != c.geom || m.Stereo != c.stereo || m.Eye != c.eye || m.FisheyeFov != c.lens {
			t.Errorf("%dx%d %s: %+v", c.w, c.h, c.path, m)
		}
	}
}
