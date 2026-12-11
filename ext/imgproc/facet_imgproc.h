#ifndef FACET_IMGPROC_H
#define FACET_IMGPROC_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

int facet_img_has_libwebp(void);

unsigned char* facet_img_decode_rgba(
    const unsigned char* data,
    int len,
    int* out_w,
    int* out_h
);

float* facet_decode_hdr(
    const unsigned char* data,
    int len,
    int* out_w,
    int* out_h
);

void facet_free_float(float* ptr);

unsigned char* facet_img_resize_rgba(
    const unsigned char* src,
    int sw,
    int sh,
    int dw,
    int dh,
    int filter_id
);

unsigned char* facet_img_resize_rgba_ex(
    const unsigned char* src,
    int sw,
    int sh,
    int dw,
    int dh,
    int filter_id,
    int is_srgb
);

unsigned char* facet_img_encode_png(
    const unsigned char* rgba,
    int w,
    int h,
    size_t* out_len
);

unsigned char* facet_img_encode_jpeg(
    const unsigned char* rgba,
    int w,
    int h,
    int quality,
    size_t* out_len
);

unsigned char* facet_img_encode_webp(
    const unsigned char* rgba,
    int w,
    int h,
    float quality,
    int lossless,
    size_t* out_len
);

void facet_img_free(void* ptr);

#ifdef __cplusplus
}
#endif

#endif
