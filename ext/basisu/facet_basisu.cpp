#include "facet_basisu.h"
#include "encoder/basisu_comp.h"

#include <algorithm>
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
    if (!rgba || w <= 0 || h <= 0 || !out_len) {
        return nullptr;
    }
    *out_len = 0;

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
    if (is_uastc != 0) {
        params.set_format_mode(basist::basis_tex_format::cUASTC_LDR_4x4);
        params.m_ktx2_uastc_supercompression = basist::KTX2_SS_ZSTANDARD;
        params.m_ktx2_zstd_supercompression_level = 6;
        if (q <= 40) {
            params.m_pack_uastc_ldr_4x4_flags = basisu::cPackUASTCLevelFastest;
        } else if (q <= 75) {
            params.m_pack_uastc_ldr_4x4_flags = basisu::cPackUASTCLevelFaster;
        } else if (q <= 90) {
            params.m_pack_uastc_ldr_4x4_flags = basisu::cPackUASTCLevelDefault;
        } else {
            params.m_pack_uastc_ldr_4x4_flags = basisu::cPackUASTCLevelSlower;
        }
        // Keep data/normal UASTC blocks crisp without RDO loss; still Zstd-supercompressed.
        params.m_rdo_uastc_ldr_4x4 = (is_srgb != 0);
    } else {
        params.set_format_mode(basist::basis_tex_format::cETC1S);
        params.m_quality_level = std::clamp(1 + (q * 254) / 100, 1, 255);
    }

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

void facet_basisu_free(void* ptr) {
    std::free(ptr);
}

}  // extern "C"
