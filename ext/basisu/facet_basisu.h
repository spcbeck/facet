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

FACET_BASISU_EXPORT void facet_basisu_free(void* ptr);

#ifdef __cplusplus
}
#endif

#endif
