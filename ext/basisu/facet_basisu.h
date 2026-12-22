#ifndef FACET_BASISU_H
#define FACET_BASISU_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

#if defined(__GNUC__) || defined(__clang__)
#define FACET_BASISU_EXPORT __attribute__((visibility("default")))
#else
#define FACET_BASISU_EXPORT
#endif

#define FACET_BASISU_MODE_ETC1S 0
#define FACET_BASISU_MODE_UASTC_LDR_4X4 1
#define FACET_BASISU_MODE_XUASTC_LDR_4X4 2
#define FACET_BASISU_MODE_XUASTC_LDR_5X4 3
#define FACET_BASISU_MODE_XUASTC_LDR_5X5 4
#define FACET_BASISU_MODE_XUASTC_LDR_6X5 5
#define FACET_BASISU_MODE_XUASTC_LDR_6X6 6
#define FACET_BASISU_MODE_XUASTC_LDR_8X5 7
#define FACET_BASISU_MODE_XUASTC_LDR_8X6 8
#define FACET_BASISU_MODE_XUASTC_LDR_10X5 9
#define FACET_BASISU_MODE_XUASTC_LDR_10X6 10
#define FACET_BASISU_MODE_XUASTC_LDR_8X8 11
#define FACET_BASISU_MODE_XUASTC_LDR_10X8 12
#define FACET_BASISU_MODE_XUASTC_LDR_10X10 13
#define FACET_BASISU_MODE_XUASTC_LDR_12X10 14
#define FACET_BASISU_MODE_XUASTC_LDR_12X12 15
#define FACET_BASISU_MODE_UASTC_HDR_4X4 20
#define FACET_BASISU_MODE_UASTC_HDR_6X6I 21

#define FACET_BASISU_BLOCK_BC7 0
#define FACET_BASISU_BLOCK_BC7_SRGB 1
#define FACET_BASISU_BLOCK_ETC2_RGB8 2
#define FACET_BASISU_BLOCK_ETC2_RGB8_SRGB 3
#define FACET_BASISU_BLOCK_ETC2_RGBA8 4
#define FACET_BASISU_BLOCK_ETC2_RGBA8_SRGB 5

FACET_BASISU_EXPORT int facet_basisu_available(void);

FACET_BASISU_EXPORT unsigned char* facet_basisu_encode_ktx2(
    const unsigned char* rgba,
    int w,
    int h,
    int is_uastc,
    int is_srgb,
    int quality,
    int gen_mips,
    int threads,
    size_t* out_len
);

FACET_BASISU_EXPORT unsigned char* facet_basisu_encode_ktx2_ex(
    const unsigned char* rgba,
    int w,
    int h,
    int mode,
    int is_srgb,
    int quality,
    int effort,
    int gen_mips,
    int rdo,
    int threads,
    size_t* out_len
);

FACET_BASISU_EXPORT unsigned char* facet_basisu_encode_ktx2_hdr(
    const float* const* level_face_rgba,
    const int* level_widths,
    const int* level_heights,
    int num_levels,
    int num_faces,
    int mode,
    int quality,
    int effort,
    int gen_mips,
    int threads,
    size_t* out_len
);

FACET_BASISU_EXPORT void facet_basisu_free(void* ptr);

#ifdef __cplusplus
}
#endif

#endif
