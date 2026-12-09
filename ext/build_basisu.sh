#!/usr/bin/env sh
set -eu

FORCE=0
if [ "${1:-}" = "--force" ]; then
  FORCE=1
fi

SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
EXT_DIR="$(cd "$(dirname "$0")" && pwd)/basisu"
CC="${CC:-$(command -v clang || command -v gcc || command -v cc)}"
CXX="${CXX:-$(command -v clang++ || command -v c++ || echo g++)}"

cd "$EXT_DIR"

ARCH="$(uname -m)"
if [ -n "${FACET_BASISU_SSE:-}" ]; then
  USE_SSE="$FACET_BASISU_SSE"
else
  case "$ARCH" in
    x86_64|amd64) USE_SSE=1 ;;
    *) USE_SSE=0 ;;
  esac
fi

if [ "$USE_SSE" = "1" ]; then
  SSE_FLAGS="-DBASISU_SUPPORT_SSE=1 -msse4.1"
else
  SSE_FLAGS="-DBASISU_SUPPORT_SSE=0"
fi

if [ "$FORCE" -eq 0 ] && [ -f libfacet_basisu.a ] && [ -f libbasisu.flags ]; then
  PREV_FLAGS="$(cat libbasisu.flags)"
  if [ "$PREV_FLAGS" = "$SSE_FLAGS" ]; then
    NEWER="$(find . "$SCRIPT_PATH" \( -name '*.c' -o -name '*.cpp' -o -name '*.h' -o -name '*.inl' -o -name '*.inc' -o -name 'build_basisu.sh' \) -newer libfacet_basisu.a 2>/dev/null || true)"
    if [ -z "$NEWER" ]; then
      echo "Up to date: $EXT_DIR/libfacet_basisu.a"
      exit 0
    fi
  fi
fi

rm -f ./*.o ./encoder/*.o ./transcoder/*.o ./zstd/*.o ./libfacet_basisu.a

COMMON_DEFS="$SSE_FLAGS -DBASISU_SUPPORT_ASTCENC=0 -DBASISU_DISABLE_ANDROID_ASTC_DECOMP=1 -DBASISD_SUPPORT_KTX2_ZSTD=1"
INC_FLAGS="-I$EXT_DIR -I$EXT_DIR/encoder -I$EXT_DIR/transcoder -I$EXT_DIR/zstd"
CXXFLAGS="-O3 -std=c++17 -fPIC -fno-strict-aliasing -D_LARGEFILE64_SOURCE=1 -D_FILE_OFFSET_BITS=64 $COMMON_DEFS $INC_FLAGS"

"$CC" -O3 -fPIC -fno-strict-aliasing -c "$EXT_DIR/zstd/zstd.c" -o "$EXT_DIR/zstd/zstd.o"

CPP_SRCS="
encoder/basisu_astc_hdr_6x6_enc.cpp
encoder/basisu_astc_hdr_common.cpp
encoder/basisu_astc_ldr_common.cpp
encoder/basisu_astc_ldr_encode.cpp
encoder/basisu_astc_ldr_fencode.cpp
encoder/basisu_backend.cpp
encoder/basisu_basis_file.cpp
encoder/basisu_bc15_spmd.cpp
encoder/basisu_bc15_spmd_sse.cpp
encoder/basisu_bc7e_scalar.cpp
encoder/basisu_bc7enc.cpp
encoder/basisu_comp.cpp
encoder/basisu_dds_export.cpp
encoder/basisu_enc.cpp
encoder/basisu_etc.cpp
encoder/basisu_frontend.cpp
encoder/basisu_gpu_texture.cpp
encoder/basisu_kernels_sse.cpp
encoder/basisu_opencl.cpp
encoder/basisu_pvrtc1_4.cpp
encoder/basisu_resample_filters.cpp
encoder/basisu_resampler.cpp
encoder/basisu_ssim.cpp
encoder/basisu_tinyexr.cpp
encoder/basisu_uastc_enc.cpp
encoder/basisu_uastc_hdr_4x4_enc.cpp
encoder/basisu_xbc7_encode.cpp
encoder/jpgd.cpp
encoder/pvpngreader.cpp
transcoder/basisu_transcoder.cpp
facet_basisu.cpp
"

JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"
printf '%s\n' $CPP_SRCS | grep -v '^$' | xargs -n 1 -P "$JOBS" sh -c '
  src="$1"
  obj="${src%.cpp}.o"
  exec '"$CXX"' '"$CXXFLAGS"' -c "$src" -o "$obj"
' sh

OBJS="zstd/zstd.o"
for src in $CPP_SRCS; do
  OBJS="$OBJS ${src%.cpp}.o"
done

# shellcheck disable=SC2086
ar rcs libfacet_basisu.a $OBJS
printf '%s\n' "$SSE_FLAGS" > libbasisu.flags
if [ "$USE_SSE" = "1" ]; then
  echo "Built $EXT_DIR/libfacet_basisu.a (with SSE4.1)"
else
  echo "Built $EXT_DIR/libfacet_basisu.a"
fi
