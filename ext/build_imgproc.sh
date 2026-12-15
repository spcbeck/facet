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
  if [ "${FACET_STATIC_WEBP:-0}" = "1" ]; then
    WEBP_LDFLAGS="$(pkg-config --static --libs libwebp)"
  else
    WEBP_LDFLAGS="$(pkg-config --libs libwebp)"
  fi
elif [ -d "/opt/homebrew/opt/webp/include" ]; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP -I/opt/homebrew/opt/webp/include"
  WEBP_LDFLAGS="-L/opt/homebrew/opt/webp/lib -lwebp"
  if [ "${FACET_STATIC_WEBP:-0}" = "1" ]; then
    WEBP_LDFLAGS="$WEBP_LDFLAGS -lsharpyuv"
  fi
elif [ -d "/usr/local/opt/webp/include" ]; then
  WEBP_CFLAGS="-DFACET_HAVE_LIBWEBP -I/usr/local/opt/webp/include"
  WEBP_LDFLAGS="-L/usr/local/opt/webp/lib -lwebp"
  if [ "${FACET_STATIC_WEBP:-0}" = "1" ]; then
    WEBP_LDFLAGS="$WEBP_LDFLAGS -lsharpyuv"
  fi
fi

ZLIB_CFLAGS=""
ZLIB_LDFLAGS=""
if command -v pkg-config >/dev/null 2>&1 && pkg-config --exists zlib 2>/dev/null; then
  ZLIB_CFLAGS="-DFACET_HAVE_ZLIB $(pkg-config --cflags zlib)"
  ZLIB_LDFLAGS="$(pkg-config --libs zlib)"
else
  TMP_ZTEST="$(mktemp /tmp/facet_ztest_XXXXXX.c)"
  TMP_ZBIN="${TMP_ZTEST%.c}"
  printf '#include <zlib.h>\nint main(void) { return (int)compressBound(16); }\n' > "$TMP_ZTEST"
  if "$CC" "$TMP_ZTEST" -lz -o "$TMP_ZBIN" >/dev/null 2>&1; then
    ZLIB_CFLAGS="-DFACET_HAVE_ZLIB"
    ZLIB_LDFLAGS="-lz"
  fi
  rm -f "$TMP_ZTEST" "$TMP_ZBIN"
fi

COMBINED_LDFLAGS="$(printf '%s %s' "$WEBP_LDFLAGS" "$ZLIB_LDFLAGS" | sed 's/^ *//;s/ *$//;s/  */ /g')"

if [ "$FORCE" -eq 0 ] && [ -f libfacet_imgproc.a ] && [ -f libwebp.ldflags ]; then
  PREV_LDFLAGS="$(cat libwebp.ldflags)"
  if [ "$PREV_LDFLAGS" = "$COMBINED_LDFLAGS" ]; then
    NEWER="$(find . "$SCRIPT_PATH" -maxdepth 1 \( -name '*.c' -o -name '*.h' -o -name 'build_imgproc.sh' \) -newer libfacet_imgproc.a 2>/dev/null || true)"
    if [ -z "$NEWER" ]; then
      echo "Up to date: $EXT_DIR/libfacet_imgproc.a"
      exit 0
    fi
  fi
fi

rm -f ./*.o ./libfacet_imgproc.a

# shellcheck disable=SC2086
"$CC" -O3 -fPIC $WEBP_CFLAGS $ZLIB_CFLAGS -c facet_imgproc.c -o facet_imgproc.o
ar rcs libfacet_imgproc.a facet_imgproc.o
printf '%s\n' "$COMBINED_LDFLAGS" > libwebp.ldflags
echo "Built $EXT_DIR/libfacet_imgproc.a${WEBP_CFLAGS:+ (with libwebp)}${ZLIB_CFLAGS:+ (with zlib)}"
