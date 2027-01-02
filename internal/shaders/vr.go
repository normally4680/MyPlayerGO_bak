package shaders

import (
	"fmt"
	"strings"
)

// The VR 全景播放 extension: the projection's shader and its stamp, as
// build/tools/extpack packs them. VrABI numbers what the two sides agree on
// (the parameters and what they mean): raise it with any change of them, and
// publish the extension with the app.
const (
	VrFile  = "vr-projection.glsl"
	VrStamp = "vr-projection.json"
	VrABI   = 1
)

// VrLicense goes beside the shader.
const VrLicense = `VR projection shader for MyPlayerGO
https://github.com/WhiteBr1ck/MyPlayerGO

Adapted from mpv360 (https://github.com/kasper93/mpv360):

MIT License

Copyright (c) 2025 Kacper Michajłow

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
`

// VrProjectionGLSL renders 180° / 360° / fisheye / cylindrical / EAC VR
// videos as a rectilinear viewport on a flat monitor.
//
// Based on kasper93/mpv360 (MIT) with output-resolution sampling and
// dual_horiz_equirectangular / mono fisheye projections. All parameters use
// DYNAMIC floats so camera drags and mode switches never trigger shader
// recompilation under vo=gpu-next (libplacebo). Hooked at MAINPRESUB so
// subtitles and MyPlayerGO's OUTPUT shaders (tone lift, HDR analysis, island
// blur) remain undistorted and unaffected.
func VrProjectionGLSL() string {
	var b strings.Builder
	param := func(name, def string) {
		fmt.Fprintf(&b, "//!PARAM %s\n//!TYPE DYNAMIC float\n%s\n\n", name, def)
	}
	param("vrFov", "1.745329252")     // horizontal FOV in radians (default 100°)
	param("vrYaw", "0.0")             // horizontal rotation in radians
	param("vrPitch", "0.0")           // vertical rotation in radians
	param("vrRoll", "0.0")            // camera roll in radians
	param("vrProj", "2.0")            // 0..9 projection index
	param("vrEye", "0.0")             // 0=left, 1=right, 2=both
	param("vrFishFov", "3.141592654") // fisheye lens FOV in radians (default 180°)
	param("vrSample", "0.0")          // 0=linear, 1=mitchell, 2=lanczos

	b.WriteString(`//!HOOK MAINPRESUB
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!BIND HOOKED
//!DESC MyPlayerGO VR 180/360 Projection

#define M_PI 3.1415926535897932

#define VR_EQUIRECT 0
#define VR_DUAL_FISHEYE 1
#define VR_DUAL_HALF_EQUIRECT 2
#define VR_HALF_EQUIRECT 3
#define VR_DUAL_VERT_EQUIRECT 4
#define VR_CYLINDRICAL 5
#define VR_EAC 6
#define VR_DUAL_EAC 7
#define VR_DUAL_HORIZ_EQUIRECT 8
#define VR_FISHEYE 9

#define VR_EYE_LEFT 0
#define VR_EYE_RIGHT 1
#define VR_EYE_BOTH 2

#define VR_SAMPLE_LINEAR 0
#define VR_SAMPLE_MITCHELL 1
#define VR_SAMPLE_LANCZOS 2

float vr_sinc(float x) {
    if (abs(x) < 1e-6) return 1.0;
    x *= M_PI;
    return sin(x) / x;
}

float vr_weight(float x, int samp) {
    if (samp == VR_SAMPLE_MITCHELL) {
        x = abs(x);
        float b = 1.0 / 3.0, c = 1.0 / 3.0;
        float p0 = (6.0 - 2.0 * b) / 6.0,
              p2 = (-18.0 + 12.0 * b + 6.0 * c) / 6.0,
              p3 = (12.0 - 9.0 * b - 6.0 * c) / 6.0,
              q0 = (8.0 * b + 24.0 * c) / 6.0,
              q1 = (-12.0 * b - 48.0 * c) / 6.0,
              q2 = (6.0 * b + 30.0 * c) / 6.0,
              q3 = (-b - 6.0 * c) / 6.0;
        if (x < 1.0) return p0 + x * x * (p2 + x * p3);
        if (x < 2.0) return q0 + x * (q1 + x * (q2 + x * q3));
        return 0.0;
    } else if (samp == VR_SAMPLE_LANCZOS) {
        if (abs(x) >= 3.0) return 0.0;
        return vr_sinc(x) * vr_sinc(x / 3.0);
    }
    return 0.0;
}

vec4 vr_sample_pt(vec2 coord, int samp) {
    vec2 pt_coord = coord * HOOKED_size - 0.5;
    vec2 base_coord = floor(pt_coord);
    vec2 frac_coord = pt_coord - base_coord;

    int kernel_size = (samp == VR_SAMPLE_MITCHELL) ? 2 : 3;
    int start = -kernel_size + 1;
    int end = kernel_size;

    vec4 result = vec4(0.0);
    float weight_sum = 0.0;

    for (int y = start; y <= end; y++) {
        for (int x = start; x <= end; x++) {
            vec2 sample_coord = (base_coord + vec2(float(x), float(y)) + 0.5) / HOOKED_size;
            float wx = vr_weight(float(x) - frac_coord.x, samp);
            float wy = vr_weight(float(y) - frac_coord.y, samp);
            float w = wx * wy;
            if (w != 0.0) {
                result += HOOKED_tex(sample_coord) * w;
                weight_sum += w;
            }
        }
    }
    return weight_sum > 0.0 ? result / weight_sum : result;
}

vec4 vr_sample_tex(vec2 coord, int samp) {
    if (samp == VR_SAMPLE_LINEAR) {
        return HOOKED_tex(coord);
    }
    return vr_sample_pt(coord, samp);
}

bool vr_is_stereo(int proj) {
    return proj == VR_DUAL_FISHEYE ||
           proj == VR_DUAL_HALF_EQUIRECT ||
           proj == VR_DUAL_VERT_EQUIRECT ||
           proj == VR_DUAL_EAC ||
           proj == VR_DUAL_HORIZ_EQUIRECT;
}

vec2 vr_sample_dual_fisheye(vec3 dir, int source_eye) {
    dir = normalize(dir);
    float theta = acos(clamp(dir.z, -1.0, 1.0));
    float phi = atan(dir.y, dir.x);
    float r = theta / max(vrFishFov * 0.5, 1e-4);
    if (r > 1.0) return vec2(-1000.0);
    vec2 pos = vec2(cos(phi), sin(phi)) * r;
    if (source_eye == VR_EYE_LEFT)
        return vec2(0.25 + pos.x * 0.25, 0.5 + pos.y * 0.5);
    return vec2(0.75 + pos.x * 0.25, 0.5 + pos.y * 0.5);
}

vec2 vr_sample_fisheye(vec3 dir) {
    dir = normalize(dir);
    float theta = acos(clamp(dir.z, -1.0, 1.0));
    float phi = atan(dir.y, dir.x);
    float r = theta / max(vrFishFov * 0.5, 1e-4);
    if (r > 1.0) return vec2(-1000.0);
    vec2 pos = vec2(cos(phi), sin(phi)) * r;
    return vec2(0.5 + pos.x * 0.5, 0.5 + pos.y * 0.5);
}

vec2 vr_sample_dual_vert_equirect(vec3 dir, int source_eye) {
    float lon = atan(dir.x, dir.z);
    float lat = asin(clamp(dir.y, -1.0, 1.0));
    float u = (lon + M_PI) / (2.0 * M_PI);
    float v = (lat + M_PI * 0.5) / M_PI;
    v *= 0.5;
    v += (source_eye == VR_EYE_LEFT) ? 0.0 : 0.5;
    v = clamp(v, (source_eye == VR_EYE_LEFT) ? 0.0 : 0.5, (source_eye == VR_EYE_LEFT) ? 0.5 : 1.0);
    return vec2(u, v);
}

vec2 vr_sample_dual_horiz_equirect(vec3 dir, int source_eye) {
    float lon = atan(dir.x, dir.z);
    float lat = asin(clamp(dir.y, -1.0, 1.0));
    float u = (lon + M_PI) / (2.0 * M_PI);
    float v = (lat + M_PI * 0.5) / M_PI;
    u *= 0.5;
    u += (source_eye == VR_EYE_LEFT) ? 0.0 : 0.5;
    u = clamp(u, (source_eye == VR_EYE_LEFT) ? 0.0 : 0.5, (source_eye == VR_EYE_LEFT) ? 0.5 : 1.0);
    return vec2(u, v);
}

vec2 vr_sample_dual_half_equirect(vec3 dir, int source_eye) {
    if (dir.z < 0.0) return vec2(-1000.0);
    float lon = atan(dir.x, dir.z);
    float lat = asin(clamp(dir.y, -1.0, 1.0));
    float u = (lon + M_PI * 0.5) / (2.0 * M_PI);
    float v = (lat + M_PI * 0.5) / M_PI;
    u += (source_eye == VR_EYE_LEFT) ? 0.0 : 0.5;
    u = clamp(u, (source_eye == VR_EYE_LEFT) ? 0.0 : 0.5, (source_eye == VR_EYE_LEFT) ? 0.5 : 1.0);
    return vec2(u, v);
}

vec2 vr_sample_half_equirect(vec3 dir) {
    if (dir.z < 0.0) return vec2(-1000.0);
    float lon = atan(dir.x, dir.z);
    float lat = asin(clamp(dir.y, -1.0, 1.0));
    return vec2((lon + M_PI * 0.5) / M_PI, (lat + M_PI * 0.5) / M_PI);
}

vec2 vr_sample_equirect(vec3 dir) {
    float lon = atan(dir.x, dir.z);
    float lat = asin(clamp(dir.y, -1.0, 1.0));
    return vec2((lon + M_PI) / (2.0 * M_PI), (lat + M_PI * 0.5) / M_PI);
}

vec2 vr_sample_cylindrical(vec3 dir) {
    float u = (atan(dir.x, dir.z) + M_PI) / (2.0 * M_PI);
    float v = dir.y / max(length(dir.xz), 1e-6);
    return (v < -1.0 || v > 1.0) ? vec2(-1000.0) : vec2(u, (v + 1.0) * 0.5);
}

vec2 vr_sample_eac(vec3 dir, int source_eye, bool stereo) {
    vec3 abs_dir = abs(dir);
    int face;
    vec3 view;
    if (abs_dir.x >= abs_dir.y && abs_dir.x >= abs_dir.z) {
        face = (dir.x > 0.0) ? 2 : 0;
        view = (dir.x > 0.0) ? vec3(-dir.z, dir.y, dir.x) : vec3(dir.z, dir.y, -dir.x);
    } else if (abs_dir.y >= abs_dir.z) {
        face = (dir.y > 0.0) ? 3 : 5;
        view = (dir.y > 0.0) ? vec3(dir.x, -dir.z, dir.y) : vec3(dir.x, dir.z, -dir.y);
    } else {
        face = (dir.z > 0.0) ? 1 : 4;
        view = (dir.z > 0.0) ? vec3(dir.x, dir.y, dir.z) : vec3(-dir.x, dir.y, -dir.z);
    }
    vec2 uv = vec2(atan(view.x, view.z), atan(view.y, view.z)) * (2.0 / M_PI) + 0.5;
    if (face == 3 || face == 5) {
        uv = vec2(uv.y, 1.0 - uv.x);
    } else if (face == 4) {
        uv = vec2(1.0 - uv.y, uv.x);
    }
    ivec2 grid = ivec2(face % 3, face / 3);
    if (stereo) {
        grid = ivec2(grid.y, 2 - grid.x);
        uv = vec2(uv.y, 1.0 - uv.x);
        if (source_eye == VR_EYE_RIGHT) grid.x += 2;
    }
    vec2 border = vec2(2.0) / HOOKED_size;
    vec2 face_size = stereo
        ? vec2(1.0 / 4.0, (1.0 - 2.0 * border.y) / 3.0)
        : vec2((1.0 - 2.0 * border.x) / 3.0, 1.0 / 2.0);
    vec2 uv_start = vec2(grid) * face_size;
    vec2 uv_end = uv_start + face_size;
    uv_start += border;
    uv_end += stereo ? vec2(-border.x, border.y) : vec2(border.x, -border.y);
    return mix(uv_start, uv_end, uv);
}

vec4 vr_render(vec2 uv, int source_eye, int proj, int samp, bool stereo, bool split_both) {
    float aspect = target_size.x / max(target_size.y, 1.0);
    if (split_both) aspect *= 0.5;

    float fov = clamp(vrFov, 0.15, M_PI - 0.05);
    float fov_scale_x = tan(fov * 0.5);
    float fov_scale_y = fov_scale_x / max(aspect, 1e-4);

    vec2 scaled_uv = uv * vec2(fov_scale_x, fov_scale_y);
    vec3 view_dir = normalize(vec3(scaled_uv, 1.0));

    float cy = cos(vrYaw), sy = sin(vrYaw);
    float cp = cos(vrPitch), sp = sin(vrPitch);
    float cr = cos(vrRoll), sr = sin(vrRoll);
    mat3 rot_yaw = mat3(cy, 0.0, -sy, 0.0, 1.0, 0.0, sy, 0.0, cy);
    mat3 rot_pitch = mat3(1.0, 0.0, 0.0, 0.0, cp, sp, 0.0, -sp, cp);
    mat3 rot_roll = mat3(cr, sr, 0.0, -sr, cr, 0.0, 0.0, 0.0, 1.0);

    vec3 dir = rot_yaw * rot_pitch * rot_roll * view_dir;

    vec2 coord = vec2(-1000.0);
    if (proj == VR_DUAL_FISHEYE) {
        coord = vr_sample_dual_fisheye(dir, source_eye);
    } else if (proj == VR_DUAL_HALF_EQUIRECT) {
        coord = vr_sample_dual_half_equirect(dir, source_eye);
    } else if (proj == VR_DUAL_VERT_EQUIRECT) {
        coord = vr_sample_dual_vert_equirect(dir, source_eye);
    } else if (proj == VR_DUAL_HORIZ_EQUIRECT) {
        coord = vr_sample_dual_horiz_equirect(dir, source_eye);
    } else if (proj == VR_FISHEYE) {
        coord = vr_sample_fisheye(dir);
    } else if (proj == VR_HALF_EQUIRECT) {
        coord = vr_sample_half_equirect(dir);
    } else if (proj == VR_EQUIRECT) {
        coord = vr_sample_equirect(dir);
    } else if (proj == VR_CYLINDRICAL) {
        coord = vr_sample_cylindrical(dir);
    } else if (proj == VR_EAC || proj == VR_DUAL_EAC) {
        coord = vr_sample_eac(dir, source_eye, stereo);
    }

    if (coord.x < -999.0) return vec4(0.0, 0.0, 0.0, 1.0);
    return vr_sample_tex(coord, samp);
}

vec4 hook() {
    vec2 uv = HOOKED_pos;
    int proj = int(vrProj + 0.5);
    int eye = int(vrEye + 0.5);
    int samp = int(vrSample + 0.5);
    bool stereo = vr_is_stereo(proj);

    if (eye == VR_EYE_BOTH && stereo) {
        int source_eye = (uv.x < 0.5) ? VR_EYE_LEFT : VR_EYE_RIGHT;
        if (source_eye == VR_EYE_RIGHT) uv.x -= 0.5;
        uv.x *= 2.0;
        return vr_render(uv * 2.0 - 1.0, source_eye, proj, samp, stereo, true);
    }
    return vr_render(uv * 2.0 - 1.0, eye, proj, samp, stereo, false);
}
`)
	return b.String()
}
