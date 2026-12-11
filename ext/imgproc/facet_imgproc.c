#include "facet_imgproc.h"

#include <stdlib.h>
#include <string.h>

#define STB_IMAGE_IMPLEMENTATION
#define STBI_ONLY_PNG
#define STBI_ONLY_JPEG
#define STBI_ONLY_HDR
#define STBI_NO_STDIO
#include "stb_image.h"

#define STB_IMAGE_RESIZE_IMPLEMENTATION
#include "stb_image_resize2.h"

#ifdef FACET_HAVE_ZLIB
#include <zlib.h>
static unsigned char* facet_zlib_compress(unsigned char* data, int data_len, int* out_len, int quality) {
    int lvl = (quality >= 1 && quality <= 9) ? quality : 7;
    uLongf dest_len = compressBound((uLong)data_len);
    unsigned char* dest = (unsigned char*)malloc((size_t)dest_len);
    if (!dest) return NULL;
    if (compress2(dest, &dest_len, data, (uLong)data_len, lvl) != Z_OK) {
        free(dest);
        return NULL;
    }
    *out_len = (int)dest_len;
    return dest;
}
#define STBIW_ZLIB_COMPRESS facet_zlib_compress
#endif

#define STB_IMAGE_WRITE_IMPLEMENTATION
#define STBI_WRITE_NO_STDIO
#include "stb_image_write.h"

#ifdef FACET_HAVE_LIBWEBP
#include <webp/decode.h>
#include <webp/encode.h>
#endif

typedef struct {
    unsigned char* data;
    size_t len;
    size_t cap;
    int oom;
} FacetMemBuf;

static void facet_mem_write(void* context, void* data, int size) {
    FacetMemBuf* buf = (FacetMemBuf*)context;
    if (buf->oom || size <= 0) return;

    size_t needed = buf->len + (size_t)size;
    if (needed > buf->cap) {
        size_t new_cap = buf->cap ? buf->cap : 4096;
        while (new_cap < needed) {
            new_cap *= 2;
        }
        unsigned char* next = (unsigned char*)realloc(buf->data, new_cap);
        if (!next) {
            buf->oom = 1;
            return;
        }
        buf->data = next;
        buf->cap = new_cap;
    }
    memcpy(buf->data + buf->len, data, (size_t)size);
    buf->len += (size_t)size;
}

static int facet_is_webp(const unsigned char* data, int len) {
    return data && len >= 12 &&
        memcmp(data, "RIFF", 4) == 0 &&
        memcmp(data + 8, "WEBP", 4) == 0;
}

int facet_img_has_libwebp(void) {
#ifdef FACET_HAVE_LIBWEBP
    return 1;
#else
    return 0;
#endif
}

unsigned char* facet_img_decode_rgba(
    const unsigned char* data,
    int len,
    int* out_w,
    int* out_h
) {
    if (!data || len <= 0 || !out_w || !out_h) return NULL;

    if (facet_is_webp(data, len)) {
#ifdef FACET_HAVE_LIBWEBP
        int w = 0, h = 0;
        uint8_t* decoded = WebPDecodeRGBA(data, (size_t)len, &w, &h);
        if (!decoded || w <= 0 || h <= 0) {
            if (decoded) WebPFree(decoded);
            return NULL;
        }
        size_t byte_len = (size_t)w * (size_t)h * 4;
        unsigned char* copy = (unsigned char*)malloc(byte_len);
        if (!copy) {
            WebPFree(decoded);
            return NULL;
        }
        memcpy(copy, decoded, byte_len);
        WebPFree(decoded);
        *out_w = w;
        *out_h = h;
        return copy;
#else
        return NULL;
#endif
    }

    int w = 0, h = 0, comp = 0;
    unsigned char* pixels = stbi_load_from_memory(data, len, &w, &h, &comp, 4);
    if (!pixels || w <= 0 || h <= 0) {
        if (pixels) stbi_image_free(pixels);
        return NULL;
    }
    *out_w = w;
    *out_h = h;
    return pixels;
}

unsigned char* facet_img_resize_rgba_ex(
    const unsigned char* src,
    int sw,
    int sh,
    int dw,
    int dh,
    int filter_id,
    int is_srgb
) {
    if (!src || sw <= 0 || sh <= 0 || dw <= 0 || dh <= 0) return NULL;
    size_t out_bytes = (size_t)dw * (size_t)dh * 4;
    unsigned char* dst = (unsigned char*)malloc(out_bytes);
    if (!dst) return NULL;

    stbir_filter filter = STBIR_FILTER_LANCZOS4;
    switch (filter_id) {
        case 1: filter = STBIR_FILTER_TRIANGLE; break;     /* bilinear */
        case 2: filter = STBIR_FILTER_CATMULLROM; break;   /* bicubic */
        case 3: filter = STBIR_FILTER_POINT_SAMPLE; break; /* nearest */
        default: filter = STBIR_FILTER_LANCZOS4; break;    /* lanczos */
    }

    stbir_datatype dtype = is_srgb ? STBIR_TYPE_UINT8_SRGB : STBIR_TYPE_UINT8;
    void* ok = stbir_resize(
        src, sw, sh, sw * 4,
        dst, dw, dh, dw * 4,
        STBIR_RGBA,
        dtype,
        STBIR_EDGE_CLAMP,
        filter
    );
    if (!ok) {
        free(dst);
        return NULL;
    }
    return dst;
}

unsigned char* facet_img_resize_rgba(
    const unsigned char* src,
    int sw,
    int sh,
    int dw,
    int dh,
    int filter_id
) {
    return facet_img_resize_rgba_ex(src, sw, sh, dw, dh, filter_id, 0);
}

unsigned char* facet_img_encode_png(
    const unsigned char* rgba,
    int w,
    int h,
    size_t* out_len
) {
    if (!rgba || w <= 0 || h <= 0 || !out_len) return NULL;
    size_t pixel_count = (size_t)w * (size_t)h;
    int has_alpha = 0;
    for (size_t i = 0; i < pixel_count; i++) {
        if (rgba[i * 4 + 3] != 255) {
            has_alpha = 1;
            break;
        }
    }

    FacetMemBuf buf = {NULL, 0, 0, 0};
    int ok = 0;
    if (!has_alpha) {
        unsigned char* rgb = (unsigned char*)malloc(pixel_count * 3);
        if (!rgb) return NULL;
        for (size_t i = 0; i < pixel_count; i++) {
            rgb[i * 3] = rgba[i * 4];
            rgb[i * 3 + 1] = rgba[i * 4 + 1];
            rgb[i * 3 + 2] = rgba[i * 4 + 2];
        }
        ok = stbi_write_png_to_func(facet_mem_write, &buf, w, h, 3, rgb, w * 3);
        free(rgb);
    } else {
        ok = stbi_write_png_to_func(facet_mem_write, &buf, w, h, 4, rgba, w * 4);
    }
    if (!ok || buf.oom || !buf.data) {
        free(buf.data);
        return NULL;
    }
    *out_len = buf.len;
    return buf.data;
}

unsigned char* facet_img_encode_jpeg(
    const unsigned char* rgba,
    int w,
    int h,
    int quality,
    size_t* out_len
) {
    if (!rgba || w <= 0 || h <= 0 || !out_len) return NULL;
    if (quality < 1) quality = 1;
    if (quality > 100) quality = 100;
    FacetMemBuf buf = {NULL, 0, 0, 0};
    int ok = stbi_write_jpg_to_func(facet_mem_write, &buf, w, h, 4, rgba, quality);
    if (!ok || buf.oom || !buf.data) {
        free(buf.data);
        return NULL;
    }
    *out_len = buf.len;
    return buf.data;
}

unsigned char* facet_img_encode_webp(
    const unsigned char* rgba,
    int w,
    int h,
    float quality,
    int lossless,
    size_t* out_len
) {
    if (!rgba || w <= 0 || h <= 0 || !out_len) return NULL;
#ifdef FACET_HAVE_LIBWEBP
    size_t total_bytes = (size_t)w * (size_t)h * 4;
    int has_alpha = 0;
    for (size_t i = 3; i < total_bytes; i += 4) {
        if (rgba[i] != 255) {
            has_alpha = 1;
            break;
        }
    }

    WebPConfig config;
    if (lossless) {
        if (!WebPConfigInit(&config)) return NULL;
        config.lossless = 1;
        config.quality = 85.0f;
        config.method = 5;
        config.thread_level = 1;
    } else {
        if (quality < 1.0f) quality = 1.0f;
        if (quality > 100.0f) quality = 100.0f;
        if (!WebPConfigPreset(&config, WEBP_PRESET_DEFAULT, quality)) return NULL;
        config.method = 5;
        config.use_sharp_yuv = 1;
        config.thread_level = 1;
    }

    WebPPicture pic;
    if (!WebPPictureInit(&pic)) return NULL;
    WebPMemoryWriter writer;
    WebPMemoryWriterInit(&writer);

    pic.use_argb = lossless ? 1 : 0;
    pic.width = w;
    pic.height = h;
    pic.writer = WebPMemoryWrite;
    pic.custom_ptr = &writer;

    int imported = has_alpha
        ? WebPPictureImportRGBA(&pic, rgba, w * 4)
        : WebPPictureImportRGBX(&pic, rgba, w * 4);
    if (!imported) {
        WebPPictureFree(&pic);
        WebPMemoryWriterClear(&writer);
        return NULL;
    }

    int ok = WebPEncode(&config, &pic);
    WebPPictureFree(&pic);
    if (!ok || !writer.mem || writer.size == 0) {
        WebPMemoryWriterClear(&writer);
        return NULL;
    }

    unsigned char* copy = (unsigned char*)malloc(writer.size);
    if (!copy) {
        WebPMemoryWriterClear(&writer);
        return NULL;
    }
    memcpy(copy, writer.mem, writer.size);
    *out_len = writer.size;
    WebPMemoryWriterClear(&writer);
    return copy;
#else
    (void)quality;
    (void)lossless;
    return NULL;
#endif
}

void facet_img_free(void* ptr) {
    free(ptr);
}

float* facet_decode_hdr(
    const unsigned char* data,
    int len,
    int* out_w,
    int* out_h
) {
    if (!data || len <= 0 || !out_w || !out_h) return NULL;
    int w = 0, h = 0, comp = 0;
    float* pixels = stbi_loadf_from_memory(data, len, &w, &h, &comp, 4);
    if (!pixels || w <= 0 || h <= 0) {
        if (pixels) stbi_image_free(pixels);
        return NULL;
    }
    *out_w = w;
    *out_h = h;
    return pixels;
}

void facet_free_float(float* ptr) {
    if (ptr) stbi_image_free(ptr);
}
