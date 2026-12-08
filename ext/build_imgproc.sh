#!/usr/bin/env sh
set -eu

FORCE=0
if [ "${1:-}" = "--force" ]; then
  FORCE=1
fi

SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
EXT_DIR="$(cd "$(dirname "$0")" && pwd)/imgproc"
CC="${CC:-$(command -v clang || command -v gcc || command -v cc)}"

cd "$EXT_DIR"

WEBP_CFLAGS=""
WEBP_LDFLAGS=""
if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists libwebp 2>/dev/null; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP $(pkg-config --cflags libwebp)"
  WEBP_LDFLAGS="$(pkg-config --libs libwebp)"
elif [ -d "/opt/homebrew/opt/webp/include" ]; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP -I/opt/homebrew/opt/webp/include"
  WEBP_LDFLAGS="-L/opt/homebrew/opt/webp/lib -lwebp"
elif [ -d "/usr/local/opt/webp/include" ]; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP -I/usr/local/opt/webp/include"
  WEBP_LDFLAGS="-L/usr/local/opt/webp/lib -lwebp"
fi

if [ "$FORCE" -eq 0 ] && [ -f libfacet_imgproc.a ] && [ -f libwebp.ldflags ]; then
  PREV_LDFLAGS="$(cat libwebp.ldflags)"
  if [ "$PREV_LDFLAGS" = "$WEBP_LDFLAGS" ]; then
    NEWER="$(find . "$SCRIPT_PATH" -maxdepth 1 \( -name '*.c' -o -name '*.h' -o -name 'build_imgproc.sh' \) -newer libfacet_imgproc.a 2>/dev/null || true)"
    if [ -z "$NEWER" ]; then
      echo "Up to date: $EXT_DIR/libfacet_imgproc.a"
      exit 0
    fi
  fi
fi

rm -f ./*.o ./libfacet_imgproc.a

# shellcheck disable=SC2086
"$CC" -O3 -fPIC $WEBP_CFLAGS -c facet_imgproc.c -o facet_imgproc.o
ar rcs libfacet_imgproc.a facet_imgproc.o
printf '%s\n' "$WEBP_LDFLAGS" > libwebp.ldflags
echo "Built $EXT_DIR/libfacet_imgproc.a${WEBP_CFLAGS:+ (with libwebp)}"
