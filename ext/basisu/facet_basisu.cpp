#include "facet_basisu.h"
#include "encoder/basisu_bc7e_scalar.h"
#include "encoder/basisu_comp.h"
#include "transcoder/basisu_transcoder.h"
#include "transcoder/basisu_transcoder_internal.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <mutex>
#include <vector>

namespace {
std::once_flag g_init_once;

void ensure_basisu_init() {
    std::call_once(g_init_once, []() {
        basisu::basisu_encoder_init(false, false);
        bc7e_scalar::bc7e_compress_block_init();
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

basisu::image make_ldr_image(const unsigned char* rgba, int w, int h) {
    static_assert(sizeof(basisu::color_rgba) == 4, "color_rgba must be tightly packed 4 bytes");
    basisu::image img(static_cast<uint32_t>(w), static_cast<uint32_t>(h));
    std::memcpy(
        img.get_ptr(),
        rgba,
        static_cast<size_t>(w) * static_cast<size_t>(h) * 4u
    );
    return img;
}

void configure_ldr_params(
    basisu::basis_compressor_params& params,
    basist::basis_tex_format tex_fmt,
    bool is_srgb,
    int quality,
    int effort,
    bool rdo
) {
    params.set_srgb_options(is_srgb);

    int q = std::clamp(quality, 1, 100);
    int eff = effort >= 0 ? std::clamp(effort, 0, 10) : -1;

    if (tex_fmt == basist::basis_tex_format::cUASTC_LDR_4x4) {
        int effective_q = (rdo && is_srgb) ? q : 100;
        if (eff < 0) {
            if (q <= 40) eff = 0;
            else if (q <= 75) eff = 3;
            else if (q <= 90) eff = 5;
            else eff = 8;
        }
        params.set_format_mode_and_quality_effort(tex_fmt, effective_q, eff);
        params.m_ktx2_uastc_supercompression = basist::KTX2_SS_ZSTANDARD;
        params.m_ktx2_zstd_supercompression_level = 6;
        params.m_rdo_uastc_ldr_4x4 = (rdo && is_srgb);
    } else if (tex_fmt == basist::basis_tex_format::cETC1S) {
        params.set_format_mode_and_quality_effort(tex_fmt, q, eff);
    } else {
        // XUASTC LDR 4x4-12x12 manages its own internal ZStd/arithmetic supercompression.
        params.set_format_mode_and_quality_effort(tex_fmt, q, eff);
        params.set_ldr_srgb_channel_weights(is_srgb);
    }
}

bool checked_block_layout(
    const int* level_widths,
    const int* level_heights,
    int num_levels,
    int num_faces,
    size_t bytes_per_block,
    std::vector<size_t>& level_offsets,
    std::vector<size_t>& level_sizes,
    size_t& total_bytes
) {
    level_offsets.resize(static_cast<size_t>(num_levels));
    level_sizes.resize(static_cast<size_t>(num_levels));
    total_bytes = 0;
    const size_t max_sz = std::numeric_limits<size_t>::max();
    const size_t faces_sz = static_cast<size_t>(num_faces);

    for (int lvl = 0; lvl < num_levels; ++lvl) {
        int w = level_widths[lvl];
        int h = level_heights[lvl];
        if (w <= 0 || h <= 0) {
            return false;
        }
        size_t bx = (static_cast<size_t>(w) + 3u) / 4u;
        size_t by = (static_cast<size_t>(h) + 3u) / 4u;
        if (bx > max_sz / by) {
            return false;
        }
        size_t blocks = bx * by;
        if (blocks > max_sz / bytes_per_block) {
            return false;
        }
        size_t lvl_bytes = blocks * bytes_per_block;
        if (lvl_bytes > max_sz / faces_sz) {
            return false;
        }
        size_t all_faces_bytes = lvl_bytes * faces_sz;
        if (total_bytes > max_sz - all_faces_bytes) {
            return false;
        }
        level_offsets[static_cast<size_t>(lvl)] = total_bytes;
        level_sizes[static_cast<size_t>(lvl)] = lvl_bytes;
        total_bytes += all_faces_bytes;
    }
    return total_bytes > 0;
}

unsigned char* encode_blocks_bc7(
    const unsigned char* const* level_face_rgba,
    const int* level_widths,
    const int* level_heights,
    int num_levels,
    int num_faces,
    bool is_srgb,
    int quality,
    int threads,
    size_t* out_len
) {
    std::vector<size_t> level_offsets;
    std::vector<size_t> level_sizes;
    size_t total_bytes = 0;
    if (!checked_block_layout(level_widths, level_heights, num_levels, num_faces, 16u, level_offsets, level_sizes, total_bytes)) {
        return nullptr;
    }

    unsigned char* out = static_cast<unsigned char*>(std::malloc(total_bytes));
    if (!out) {
        return nullptr;
    }

    const int q = std::clamp(quality, 1, 100);
    const bool use_bc7e = (q > 75);
    uint32_t bc7f_flags = basist::bc7f::cPackBC7FlagDefault;
    bc7e_scalar::bc7e_compress_block_params bc7e_params;
    std::memset(&bc7e_params, 0, sizeof(bc7e_params));

    if (use_bc7e) {
        if (q <= 90) {
            bc7e_scalar::bc7e_compress_block_params_init_fast(&bc7e_params, is_srgb);
        } else {
            bc7e_scalar::bc7e_compress_block_params_init_slow(&bc7e_params, is_srgb);
        }
        if (!is_srgb) {
            bc7e_params.m_weights[0] = 1;
            bc7e_params.m_weights[1] = 1;
            bc7e_params.m_weights[2] = 1;
            bc7e_params.m_weights[3] = 1;
        }
    } else if (q > 50) {
        bc7f_flags = basist::bc7f::cPackBC7FlagDefaultPartiallyAnalytical;
    }

    const size_t total_slices = static_cast<size_t>(num_levels) * static_cast<size_t>(num_faces);
    std::vector<basisu::image> images;
    images.reserve(total_slices);
    for (int lvl = 0; lvl < num_levels; ++lvl) {
        for (int face = 0; face < num_faces; ++face) {
            images.push_back(make_ldr_image(level_face_rgba[lvl * num_faces + face], level_widths[lvl], level_heights[lvl]));
        }
    }

    auto encode_row = [&](const basisu::image& img, uint32_t blocks_x, uint32_t by, unsigned char* slice_out) {
        for (uint32_t bx = 0; bx < blocks_x; ++bx) {
            basisu::color_rgba blk[16];
            img.extract_block_clamped(blk, bx * 4u, by * 4u, 4u, 4u);
            unsigned char* dst = slice_out + (static_cast<size_t>(by) * blocks_x + bx) * 16u;
            if (use_bc7e) {
                uint64_t blk64[2];
                bc7e_scalar::bc7e_compress_blocks(1, blk64, reinterpret_cast<const uint32_t*>(blk), &bc7e_params, nullptr);
                std::memcpy(dst, blk64, 16u);
            } else {
                basist::bc7f::fast_pack_bc7_auto_rgba(dst, reinterpret_cast<const basist::color_rgba*>(blk), bc7f_flags);
            }
        }
    };

    const uint32_t num_threads = threads > 1 ? static_cast<uint32_t>(threads) : 1u;
    if (num_threads > 1) {
        basisu::job_pool jp(num_threads);
        for (int lvl = 0; lvl < num_levels; ++lvl) {
            const uint32_t blocks_x = (static_cast<uint32_t>(level_widths[lvl]) + 3u) / 4u;
            const uint32_t blocks_y = (static_cast<uint32_t>(level_heights[lvl]) + 3u) / 4u;
            for (int face = 0; face < num_faces; ++face) {
                const size_t slice_idx = static_cast<size_t>(lvl * num_faces + face);
                unsigned char* slice_out = out + level_offsets[static_cast<size_t>(lvl)] + static_cast<size_t>(face) * level_sizes[static_cast<size_t>(lvl)];
                for (uint32_t by = 0; by < blocks_y; ++by) {
                    const basisu::image* img_ptr = &images[slice_idx];
                    jp.add_job([&, img_ptr, blocks_x, by, slice_out]() {
                        encode_row(*img_ptr, blocks_x, by, slice_out);
                    });
                }
            }
        }
        jp.wait_for_all();
    } else {
        for (int lvl = 0; lvl < num_levels; ++lvl) {
            const uint32_t blocks_x = (static_cast<uint32_t>(level_widths[lvl]) + 3u) / 4u;
            const uint32_t blocks_y = (static_cast<uint32_t>(level_heights[lvl]) + 3u) / 4u;
            for (int face = 0; face < num_faces; ++face) {
                const size_t slice_idx = static_cast<size_t>(lvl * num_faces + face);
                unsigned char* slice_out = out + level_offsets[static_cast<size_t>(lvl)] + static_cast<size_t>(face) * level_sizes[static_cast<size_t>(lvl)];
                for (uint32_t by = 0; by < blocks_y; ++by) {
                    encode_row(images[slice_idx], blocks_x, by, slice_out);
                }
            }
        }
    }

    *out_len = total_bytes;
    return out;
}

unsigned char* encode_blocks_etc2(
    const unsigned char* const* level_face_rgba,
    const int* level_widths,
    const int* level_heights,
    int num_levels,
    int num_faces,
    bool is_srgb,
    bool has_alpha,
    int quality,
    int threads,
    size_t* out_len
) {
    const size_t bytes_per_block = has_alpha ? 16u : 8u;
    std::vector<size_t> level_offsets;
    std::vector<size_t> level_sizes;
    size_t total_bytes = 0;
    if (!checked_block_layout(level_widths, level_heights, num_levels, num_faces, bytes_per_block, level_offsets, level_sizes, total_bytes)) {
        return nullptr;
    }

    basisu::basis_compressor_params params;
    params.m_create_ktx2_file = true;
    params.m_write_output_basis_or_ktx2_files = false;
    params.m_status_output = false;
    params.m_debug = false;
    params.m_compute_stats = false;
    params.m_mip_gen = false;
    params.set_srgb_options(is_srgb);

    if (num_faces == 6) {
        params.m_tex_type = basist::cBASISTexTypeCubemapArray;
    }

    for (int face = 0; face < num_faces; ++face) {
        params.m_source_images.push_back(
            make_ldr_image(level_face_rgba[face], level_widths[0], level_heights[0])
        );
    }

    if (num_levels > 1) {
        params.m_source_mipmap_images.resize(static_cast<size_t>(num_faces));
        for (int face = 0; face < num_faces; ++face) {
            for (int lvl = 1; lvl < num_levels; ++lvl) {
                params.m_source_mipmap_images[static_cast<size_t>(face)].push_back(
                    make_ldr_image(level_face_rgba[lvl * num_faces + face], level_widths[lvl], level_heights[lvl])
                );
            }
        }
    }

    const int q = std::clamp(quality, 1, 100);
    int eff = 8;
    if (q <= 40) eff = 0;
    else if (q <= 75) eff = 3;
    else if (q <= 90) eff = 5;

    params.set_format_mode_and_quality_effort(basist::basis_tex_format::cUASTC_LDR_4x4, 100, eff);
    params.m_ktx2_uastc_supercompression = basist::KTX2_SS_NONE;
    params.m_rdo_uastc_ldr_4x4 = false;

    uint32_t num_threads = threads > 1 ? static_cast<uint32_t>(threads) : 1u;
    basisu::job_pool jp(num_threads);
    params.m_pJob_pool = &jp;
    params.m_multithreading = (num_threads > 1);

    basisu::basis_compressor comp;
    if (!comp.init(params) || comp.process() != basisu::basis_compressor::cECSuccess) {
        return nullptr;
    }

    const basisu::uint8_vec& ktx = comp.get_output_ktx2_file();
    if (ktx.empty()) {
        return nullptr;
    }

    basist::ktx2_transcoder transcoder;
    if (!transcoder.init(ktx.get_ptr(), static_cast<uint32_t>(ktx.size()))) {
        return nullptr;
    }
    if (transcoder.get_levels() != static_cast<uint32_t>(num_levels) ||
        transcoder.get_faces() != static_cast<uint32_t>(num_faces)) {
        return nullptr;
    }
    if (!transcoder.start_transcoding()) {
        return nullptr;
    }

    unsigned char* out = static_cast<unsigned char*>(std::malloc(total_bytes));
    if (!out) {
        return nullptr;
    }

    const basist::transcoder_texture_format tfmt =
        has_alpha ? basist::transcoder_texture_format::cTFETC2_RGBA
                  : basist::transcoder_texture_format::cTFETC1_RGB;

    for (int lvl = 0; lvl < num_levels; ++lvl) {
        const uint32_t blocks_x = (static_cast<uint32_t>(level_widths[lvl]) + 3u) / 4u;
        const uint32_t blocks_y = (static_cast<uint32_t>(level_heights[lvl]) + 3u) / 4u;
        const uint32_t total_blocks = blocks_x * blocks_y;
        for (int face = 0; face < num_faces; ++face) {
            basist::ktx2_image_level_info info;
            if (!transcoder.get_image_level_info(info, static_cast<uint32_t>(lvl), 0u, static_cast<uint32_t>(face)) ||
                info.m_orig_width != static_cast<uint32_t>(level_widths[lvl]) ||
                info.m_orig_height != static_cast<uint32_t>(level_heights[lvl]) ||
                info.m_total_blocks != total_blocks) {
                std::free(out);
                return nullptr;
            }
            unsigned char* slice_out = out + level_offsets[static_cast<size_t>(lvl)] + static_cast<size_t>(face) * level_sizes[static_cast<size_t>(lvl)];
            if (!transcoder.transcode_image_level(
                    static_cast<uint32_t>(lvl),
                    0u,
                    static_cast<uint32_t>(face),
                    slice_out,
                    total_blocks,
                    tfmt,
                    0u
                )) {
                std::free(out);
                return nullptr;
            }
        }
    }

    *out_len = total_bytes;
    return out;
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

    basisu::basis_compressor_params params;
    params.m_source_images.push_back(make_ldr_image(rgba, w, h));
    params.m_create_ktx2_file = true;
    params.m_write_output_basis_or_ktx2_files = false;
    params.m_status_output = false;
    params.m_debug = false;
    params.m_compute_stats = false;
    params.m_mip_gen = (gen_mips != 0);
    configure_ldr_params(params, tex_fmt, is_srgb != 0, quality, effort, rdo != 0);

    return run_compressor(params, threads, out_len);
}

unsigned char* facet_basisu_encode_ktx2_mips(
    const unsigned char* const* level_rgba,
    const int* level_widths,
    const int* level_heights,
    int num_levels,
    int mode,
    int is_srgb,
    int quality,
    int effort,
    int rdo,
    int threads,
    size_t* out_len
) {
    if (!level_rgba || !level_widths || !level_heights || !out_len || num_levels < 1) {
        return nullptr;
    }
    *out_len = 0;

    basist::basis_tex_format tex_fmt;
    if (!map_ldr_mode(mode, tex_fmt)) {
        return nullptr;
    }

    for (int lvl = 0; lvl < num_levels; ++lvl) {
        if (!level_rgba[lvl] || level_widths[lvl] <= 0 || level_heights[lvl] <= 0) {
            return nullptr;
        }
    }

    ensure_basisu_init();

    basisu::basis_compressor_params params;
    params.m_source_images.push_back(make_ldr_image(level_rgba[0], level_widths[0], level_heights[0]));
    if (num_levels > 1) {
        params.m_source_mipmap_images.resize(1);
        for (int lvl = 1; lvl < num_levels; ++lvl) {
            params.m_source_mipmap_images[0].push_back(
                make_ldr_image(level_rgba[lvl], level_widths[lvl], level_heights[lvl])
            );
        }
    }
    params.m_create_ktx2_file = true;
    params.m_write_output_basis_or_ktx2_files = false;
    params.m_status_output = false;
    params.m_debug = false;
    params.m_compute_stats = false;
    params.m_mip_gen = false;
    configure_ldr_params(params, tex_fmt, is_srgb != 0, quality, effort, rdo != 0);

    return run_compressor(params, threads, out_len);
}

unsigned char* facet_basisu_encode_blocks(
    const unsigned char* const* level_face_rgba,
    const int* level_widths,
    const int* level_heights,
    int num_levels,
    int num_faces,
    int block_format,
    int quality,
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

    switch (block_format) {
    case FACET_BASISU_BLOCK_BC7:
        return encode_blocks_bc7(level_face_rgba, level_widths, level_heights, num_levels, num_faces, false, quality, threads, out_len);
    case FACET_BASISU_BLOCK_BC7_SRGB:
        return encode_blocks_bc7(level_face_rgba, level_widths, level_heights, num_levels, num_faces, true, quality, threads, out_len);
    case FACET_BASISU_BLOCK_ETC2_RGB8:
        return encode_blocks_etc2(level_face_rgba, level_widths, level_heights, num_levels, num_faces, false, false, quality, threads, out_len);
    case FACET_BASISU_BLOCK_ETC2_RGB8_SRGB:
        return encode_blocks_etc2(level_face_rgba, level_widths, level_heights, num_levels, num_faces, true, false, quality, threads, out_len);
    case FACET_BASISU_BLOCK_ETC2_RGBA8:
        return encode_blocks_etc2(level_face_rgba, level_widths, level_heights, num_levels, num_faces, false, true, quality, threads, out_len);
    case FACET_BASISU_BLOCK_ETC2_RGBA8_SRGB:
        return encode_blocks_etc2(level_face_rgba, level_widths, level_heights, num_levels, num_faces, true, true, quality, threads, out_len);
    default:
        return nullptr;
    }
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
