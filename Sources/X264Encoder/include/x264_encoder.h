#ifndef X264_ENCODER_H
#define X264_ENCODER_H

#include <stdint.h>

/// A small wrapper around libx264 for NV12 frames with variable frame rate.
/// Output NAL units are length-prefixed (4 bytes, AVCC), ready for an MP4 sample.
typedef struct xs_encoder xs_encoder;

typedef struct {
    const uint8_t *data;
    int size;
    int64_t pts; // microseconds
    int64_t dts; // microseconds, may be negative with B-frames
    int keyframe;
} xs_packet;

xs_encoder *xs_open(int width, int height, const char *preset, float crf, int fps_hint);

/// SPS and PPS without their length prefix.
int xs_headers(xs_encoder *enc, const uint8_t **sps, int *sps_size, const uint8_t **pps, int *pps_size);

/// Encodes one frame; pts must increase. Returns 1 if `packet` holds output, 0 if none, -1 on error.
int xs_encode(xs_encoder *enc, const uint8_t *y, int y_stride, const uint8_t *uv, int uv_stride,
              int64_t pts, xs_packet *packet);

/// Drains frames the encoder still holds. Returns 1 while it outputs packets, 0 when done.
int xs_flush(xs_encoder *enc, xs_packet *packet);

void xs_close(xs_encoder *enc);

#endif
