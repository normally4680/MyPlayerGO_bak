// Dolby Vision through Windows' own Dolby Vision Extensions, for MyPlayerGO's mpv (video/filter/vf_mpgdolby.c).
#pragma once
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
#define MPG_DOLBY_ABI 2
// The RPU's reshaping and residual, as FFmpeg's AVDOVIDataMapping has them (fixed point, coef_log2_denom).
struct mpg_dolby_curve { int pivots; int pivot[9]; int mmr[8]; int poly_order[8]; int64_t poly[8][3]; int mmr_order[8]; int64_t mmr_constant[8]; int64_t mmr_coef[8][3][7]; };
struct mpg_dolby_map { int denom, bl_bits, el_bits, vdr_bits, residual; struct mpg_dolby_curve curve[3]; int nlq_offset[3]; int64_t nlq_max[3], nlq_slope[3], nlq_threshold[3]; };
struct mpg_dolby_params { int abi; void *device; int w, h, fps_num, fps_den, profile; const char *display; void (*log)(void *, int bad, const char *); void *log_ctx; };
struct mpg_dolby_frame { void *bl; int bl_slice; void *el; int el_slice, el_w, el_h; const struct mpg_dolby_map *map; const uint8_t *rpu; size_t rpu_size; int64_t time; void *out; int out_slice; };
typedef void *(*mpg_dolby_open_fn)(const struct mpg_dolby_params *, float *peak);
// peak: the display's, in nits. Without an instance: -1 if the display isn't in HDR now, 0 if it can't work at all.
// Takes a frame in; at most two may be on their way. The result is in `out` once mpg_dolby_wait has given it back, in
// the order they came. Both return 0 for a frame that failed; one that failed to go in isn't waited for.
typedef int (*mpg_dolby_frame_fn)(void *, const struct mpg_dolby_frame *);
typedef int (*mpg_dolby_wait_fn)(void *);
typedef void (*mpg_dolby_close_fn)(void *);
#ifdef __cplusplus
}
#endif
