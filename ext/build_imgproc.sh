#!/usr/bin/env sh
set -eu

EXT_DIR="$(cd "$(dirname "$0")" && pwd)/imgproc"
CC="${CC:-$(command -v clang || command -v gcc || command -v cc)}"

cd "$EXT_DIR"
rm -f ./*.o ./libfacet_imgproc.a

WEBP_CFLAGS=""
if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists libwebp 2>/dev/null; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP $(pkg-config --cflags libwebp)"
elif [ -d "/opt/homebrew/opt/webp/include" ]; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP -I/opt/homebrew/opt/webp/include"
elif [ -d "/usr/local/opt/webp/include" ]; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP -I/usr/local/opt/webp/include"
fi

# shellcheck disable=SC2086
"$CC" -O3 -fPIC $WEBP_CFLAGS -c facet_imgproc.c -o facet_imgproc.o
ar rcs libfacet_imgproc.a facet_imgproc.o
echo "Built $EXT_DIR/libfacet_imgproc.a${WEBP_CFLAGS:+ (with libwebp)}"
