#include "x264_encoder.h"

#include <stdlib.h>
#include <string.h>
#include <x264.h>

struct xs_encoder {
    x264_t *x264;
    x264_param_t param;
    uint8_t *sps, *pps;
    int sps_size, pps_size;
};

xs_encoder *xs_open(int width, int height, const char *preset, float crf, int fps_hint) {
    xs_encoder *enc = calloc(1, sizeof(xs_encoder));
    if (!enc) return NULL;
    x264_param_t *p = &enc->param;
    if (x264_param_default_preset(p, preset, NULL) < 0) { free(enc); return NULL; }

    p->i_csp = X264_CSP_NV12;
    p->i_width = width;
    p->i_height = height;
    p->i_fps_num = fps_hint;
    p->i_fps_den = 1;
    // Timestamps in microseconds; frames only arrive when the screen changes.
    p->b_vfr_input = 1;
    p->i_timebase_num = 1;
    p->i_timebase_den = 1000000;
    p->rc.i_rc_method = X264_RC_CRF;
    p->rc.f_rf_constant = crf;
    p->i_keyint_max = fps_hint * 10;
    // AVCC output for MP4: length prefixes instead of start codes, parameter sets kept out of band.
    p->b_annexb = 0;
    p->b_repeat_headers = 0;
    // ScreenCaptureKit delivers BT.709 video range.
    p->vui.b_fullrange = 0;
    p->vui.i_colorprim = 1;
    p->vui.i_transfer = 1;
    p->vui.i_colmatrix = 1;
    p->i_log_level = X264_LOG_ERROR;

    if (x264_param_apply_profile(p, "high") < 0) { free(enc); return NULL; }
    enc->x264 = x264_encoder_open(p);
    if (!enc->x264) { free(enc); return NULL; }

    x264_nal_t *nals;
    int count;
    if (x264_encoder_headers(enc->x264, &nals, &count) < 0) { xs_close(enc); return NULL; }
    for (int i = 0; i < count; i++) {
        // Skip the 4-byte length prefix.
        uint8_t *body = nals[i].p_payload + 4;
        int size = nals[i].i_payload - 4;
        if (nals[i].i_type == NAL_SPS && !enc->sps) {
            enc->sps = malloc(size); memcpy(enc->sps, body, size); enc->sps_size = size;
        } else if (nals[i].i_type == NAL_PPS && !enc->pps) {
            enc->pps = malloc(size); memcpy(enc->pps, body, size); enc->pps_size = size;
        }
    }
    if (!enc->sps || !enc->pps) { xs_close(enc); return NULL; }
    return enc;
}

int xs_headers(xs_encoder *enc, const uint8_t **sps, int *sps_size, const uint8_t **pps, int *pps_size) {
    *sps = enc->sps; *sps_size = enc->sps_size;
    *pps = enc->pps; *pps_size = enc->pps_size;
    return 0;
}

static int output(int size, x264_nal_t *nals, x264_picture_t *out, xs_packet *packet) {
    if (size < 0) return -1;
    if (size == 0) return 0;
    // x264 guarantees the payloads of one call are contiguous.
    packet->data = nals[0].p_payload;
    packet->size = size;
    packet->pts = out->i_pts;
    packet->dts = out->i_dts;
    packet->keyframe = out->b_keyframe;
    return 1;
}

int xs_encode(xs_encoder *enc, const uint8_t *y, int y_stride, const uint8_t *uv, int uv_stride,
              int64_t pts, xs_packet *packet) {
    x264_picture_t in, out;
    x264_picture_init(&in);
    in.img.i_csp = X264_CSP_NV12;
    in.img.i_plane = 2;
    in.img.plane[0] = (uint8_t *)y;
    in.img.i_stride[0] = y_stride;
    in.img.plane[1] = (uint8_t *)uv;
    in.img.i_stride[1] = uv_stride;
    in.i_pts = pts;

    x264_nal_t *nals;
    int count;
    int size = x264_encoder_encode(enc->x264, &nals, &count, &in, &out);
    return output(size, nals, &out, packet);
}

int xs_flush(xs_encoder *enc, xs_packet *packet) {
    while (x264_encoder_delayed_frames(enc->x264) > 0) {
        x264_picture_t out;
        x264_nal_t *nals;
        int count;
        int size = x264_encoder_encode(enc->x264, &nals, &count, NULL, &out);
        if (size != 0) return output(size, nals, &out, packet);
    }
    return 0;
}

void xs_close(xs_encoder *enc) {
    if (!enc) return;
    if (enc->x264) x264_encoder_close(enc->x264);
    free(enc->sps);
    free(enc->pps);
    free(enc);
}
