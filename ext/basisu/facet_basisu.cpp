#include "facet_basisu.h"
#include "encoder/basisu_comp.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <mutex>

namespace {
std::once_flag g_init_once;

void ensure_basisu_init() {
    std::call_once(g_init_once, []() {
        basisu::basisu_encoder_init(false, false);
    });
}

bool map_ldr_mode(int mode, basist::basis_tex_format& out_fmt) {
    switch (mode) {
    case FACET_BASISU_MODE_ETC1S:
        out_fmt = basist::basis_tex_format::cETC1S;
        return true;
    case FACET_BASISU_MODE_UASTC_LDR_4X4:
        out_fmt = basist::basis_tex_format::cUASTC_LDR_4x4;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_4X4:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_4x4;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_5X4:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_5x4;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_5X5:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_5x5;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_6X5:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_6x5;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_6X6:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_6x6;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_8X5:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_8x5;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_8X6:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_8x6;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_10X5:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_10x5;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_10X6:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_10x6;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_8X8:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_8x8;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_10X8:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_10x8;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_10X10:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_10x10;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_12X10:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_12x10;
        return true;
    case FACET_BASISU_MODE_XUASTC_LDR_12X12:
        out_fmt = basist::basis_tex_format::cXUASTC_LDR_12x12;
        return true;
    default:
        return false;
    }
}

float sanitize_hdr_component(float v) {
    if (!std::isfinite(v) || v <= 0.0f) {
        return 0.0f;
    }
    if (v > 65504.0f) {
        return 65504.0f;
    }
    return v;
}

basisu::imagef make_hdr_image(const float* rgba, int w, int h) {
    basisu::imagef img(static_cast<uint32_t>(w), static_cast<uint32_t>(h));
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            const size_t idx = (static_cast<size_t>(y) * static_cast<size_t>(w) + static_cast<size_t>(x)) * 4u;
            img(static_cast<uint32_t>(x), static_cast<uint32_t>(y)) = basisu::vec4F(
                sanitize_hdr_component(rgba[idx]),
                sanitize_hdr_component(rgba[idx + 1]),
                sanitize_hdr_component(rgba[idx + 2]),
                1.0f
            );
        }
    }
    return img;
}

unsigned char* run_compressor(basisu::basis_compressor_params& params, int threads, size_t* out_len) {
    uint32_t num_threads = threads > 1 ? static_cast<uint32_t>(threads) : 1u;
    basisu::job_pool jp(num_threads);
    params.m_pJob_pool = &jp;
    params.m_multithreading = (num_threads > 1);

    basisu::basis_compressor comp;
    if (!comp.init(params)) {
        return nullptr;
    }
    if (comp.process() != basisu::basis_compressor::cECSuccess) {
        return nullptr;
    }

    const basisu::uint8_vec& ktx = comp.get_output_ktx2_file();
    if (ktx.empty()) {
        return nullptr;
    }

    unsigned char* out = static_cast<unsigned char*>(std::malloc(ktx.size()));
    if (!out) {
        return nullptr;
    }
    std::memcpy(out, ktx.get_ptr(), ktx.size());
    *out_len = ktx.size();
    return out;
}
}  // namespace

extern "C" {

int facet_basisu_available(void) {
    return 1;
}

unsigned char* facet_basisu_encode_ktx2(
    const unsigned char* rgba,
    int w,
    int h,
    int is_uastc,
    int is_srgb,
    int quality,
    int gen_mips,
    int threads,
    size_t* out_len
) {
    return facet_basisu_encode_ktx2_ex(
        rgba,
        w,
        h,
        is_uastc != 0 ? FACET_BASISU_MODE_UASTC_LDR_4X4 : FACET_BASISU_MODE_ETC1S,
        is_srgb,
        quality,
        -1,
        gen_mips,
        1,
        threads,
        out_len
    );
}

unsigned char* facet_basisu_encode_ktx2_ex(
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
) {
    if (!rgba || w <= 0 || h <= 0 || !out_len) {
        return nullptr;
    }
    *out_len = 0;

    basist::basis_tex_format tex_fmt;
    if (!map_ldr_mode(mode, tex_fmt)) {
        return nullptr;
    }

    ensure_basisu_init();

    static_assert(sizeof(basisu::color_rgba) == 4, "color_rgba must be tightly packed 4 bytes");
    basisu::image img(static_cast<uint32_t>(w), static_cast<uint32_t>(h));
    std::memcpy(
        img.get_ptr(),
        rgba,
        static_cast<size_t>(w) * static_cast<size_t>(h) * 4u
    );

    basisu::basis_compressor_params params;
    params.m_source_images.push_back(std::move(img));
    params.m_create_ktx2_file = true;
    params.m_write_output_basis_or_ktx2_files = false;
    params.m_status_output = false;
    params.m_debug = false;
    params.m_compute_stats = false;
    params.m_mip_gen = (gen_mips != 0);
    params.set_srgb_options(is_srgb != 0);

    int q = std::clamp(quality, 1, 100);
    int eff = effort >= 0 ? std::clamp(effort, 0, 10) : -1;

    if (tex_fmt == basist::basis_tex_format::cUASTC_LDR_4x4) {
        int effective_q = (rdo != 0 && is_srgb != 0) ? q : 100;
        if (eff < 0) {
            if (q <= 40) eff = 0;
            else if (q <= 75) eff = 3;
            else if (q <= 90) eff = 5;
            else eff = 8;
        }
        params.set_format_mode_and_quality_effort(tex_fmt, effective_q, eff);
        params.m_ktx2_uastc_supercompression = basist::KTX2_SS_ZSTANDARD;
        params.m_ktx2_zstd_supercompression_level = 6;
        params.m_rdo_uastc_ldr_4x4 = (rdo != 0 && is_srgb != 0);
    } else if (tex_fmt == basist::basis_tex_format::cETC1S) {
        params.set_format_mode_and_quality_effort(tex_fmt, q, eff);
    } else {
        // XUASTC LDR 4x4-12x12 manages its own internal ZStd/arithmetic supercompression.
        params.set_format_mode_and_quality_effort(tex_fmt, q, eff);
        params.set_ldr_srgb_channel_weights(is_srgb != 0);
    }

    return run_compressor(params, threads, out_len);
}

unsigned char* facet_basisu_encode_ktx2_hdr(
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
) {
    if (!level_face_rgba || !level_widths || !level_heights || !out_len) {
        return nullptr;
    }
    *out_len = 0;
    if (num_levels < 1 || (num_faces != 1 && num_faces != 6)) {
        return nullptr;
    }

    basist::basis_tex_format hdr_fmt;
    if (mode == FACET_BASISU_MODE_UASTC_HDR_4X4) {
        hdr_fmt = basist::basis_tex_format::cUASTC_HDR_4x4;
    } else if (mode == FACET_BASISU_MODE_UASTC_HDR_6X6I) {
        hdr_fmt = basist::basis_tex_format::cUASTC_HDR_6x6_INTERMEDIATE;
    } else {
        return nullptr;
    }

    for (int lvl = 0; lvl < num_levels; ++lvl) {
        if (level_widths[lvl] <= 0 || level_heights[lvl] <= 0) {
            return nullptr;
        }
        for (int face = 0; face < num_faces; ++face) {
            if (!level_face_rgba[lvl * num_faces + face]) {
                return nullptr;
            }
        }
    }

    ensure_basisu_init();

    basisu::basis_compressor_params params;
    params.m_create_ktx2_file = true;
    params.m_write_output_basis_or_ktx2_files = false;
    params.m_status_output = false;
    params.m_debug = false;
    params.m_compute_stats = false;
    params.set_srgb_options(false);

    if (num_faces == 6) {
        params.m_tex_type = basist::cBASISTexTypeCubemapArray;
    }

    for (int face = 0; face < num_faces; ++face) {
        params.m_source_images_hdr.push_back(
            make_hdr_image(level_face_rgba[face], level_widths[0], level_heights[0])
        );
    }

    if (num_levels > 1) {
        params.m_source_mipmap_images_hdr.resize(static_cast<size_t>(num_faces));
        for (int face = 0; face < num_faces; ++face) {
            for (int lvl = 1; lvl < num_levels; ++lvl) {
                params.m_source_mipmap_images_hdr[static_cast<size_t>(face)].push_back(
                    make_hdr_image(
                        level_face_rgba[lvl * num_faces + face],
                        level_widths[lvl],
                        level_heights[lvl]
                    )
                );
            }
        }
        params.m_mip_gen = false;
    } else {
        params.m_mip_gen = (gen_mips != 0);
    }

    int q = std::clamp(quality, 1, 100);
    int eff = effort >= 0 ? std::clamp(effort, 0, 10) : -1;

    if (hdr_fmt == basist::basis_tex_format::cUASTC_HDR_4x4) {
        // UASTC HDR 4x4 does not use RDO quality; passing -1 avoids BasisU stdout warnings.
        params.set_format_mode_and_quality_effort(hdr_fmt, -1, eff);
        params.m_ktx2_uastc_supercompression = basist::KTX2_SS_ZSTANDARD;
        params.m_ktx2_zstd_supercompression_level = 6;
    } else {
        // UASTC HDR 6x6i emits its native KTX2_SS_UASTC_HDR_6x6I scheme (4).
        params.set_format_mode_and_quality_effort(hdr_fmt, q, eff);
    }

    return run_compressor(params, threads, out_len);
}

void facet_basisu_free(void* ptr) {
    std::free(ptr);
}

}  // extern "C"
