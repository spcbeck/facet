#!/usr/bin/env sh
set -eu

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

FACET_STATIC_WEBP=1 sh ext/build_all.sh --force

STATIC_DIR="$(mktemp -d /tmp/facet_static_libs_XXXXXX)"
cleanup() {
  rm -rf "$STATIC_DIR"
}
trap cleanup EXIT INT TERM

CRYSTAL_BIN="$(command -v crystal || true)"
CRYSTAL_DIR=""
if [ -n "$CRYSTAL_BIN" ]; then
  CRYSTAL_REAL="$(cd "$(dirname "$CRYSTAL_BIN")" && pwd)/$(basename "$CRYSTAL_BIN")"
  if command -v readlink >/dev/null 2>&1; then
    RESOLVED="$(readlink "$CRYSTAL_BIN" 2>/dev/null || true)"
    if [ -n "$RESOLVED" ]; then
      case "$RESOLVED" in
        /*) CRYSTAL_REAL="$RESOLVED" ;;
        *) CRYSTAL_REAL="$(cd "$(dirname "$CRYSTAL_BIN")/$(dirname "$RESOLVED")" && pwd)/$(basename "$RESOLVED")" ;;
      esac
    fi
  fi
  CRYSTAL_DIR="$(dirname "$CRYSTAL_REAL")"
fi

find_archive() {
  archive="$1"
  pc_name="$2"
  shift 2

  if [ -n "$pc_name" ] && command -v pkg-config >/dev/null 2>&1 && pkg-config --exists "$pc_name" 2>/dev/null; then
    pc_libdir="$(pkg-config --variable=libdir "$pc_name" 2>/dev/null || true)"
    if [ -n "$pc_libdir" ] && [ -f "$pc_libdir/$archive" ]; then
      printf '%s\n' "$pc_libdir/$archive"
      return 0
    fi
  fi

  if [ -n "$CRYSTAL_DIR" ]; then
    for rel in "../embedded/lib" "../lib"; do
      if [ -f "$CRYSTAL_DIR/$rel/$archive" ]; then
        printf '%s\n' "$CRYSTAL_DIR/$rel/$archive"
        return 0
      fi
    done
  fi

  if command -v brew >/dev/null 2>&1; then
    for formula in "$@"; do
      prefix="$(brew --prefix "$formula" 2>/dev/null || true)"
      if [ -n "$prefix" ] && [ -f "$prefix/lib/$archive" ]; then
        printf '%s\n' "$prefix/lib/$archive"
        return 0
      fi
    done
  fi

  for dir in /opt/homebrew/lib /usr/local/lib; do
    if [ -f "$dir/$archive" ]; then
      printf '%s\n' "$dir/$archive"
      return 0
    fi
  done

  return 1
}

link_archive() {
  archive="$1"
  pc_name="$2"
  shift 2
  found="$(find_archive "$archive" "$pc_name" "$@" || true)"
  if [ -z "$found" ]; then
    echo "Error: could not locate static archive $archive" >&2
    exit 1
  fi
  ln -sf "$found" "$STATIC_DIR/$archive"
  echo "Using $archive -> $found"
}

link_archive "libcrypto.a" "libcrypto" openssl@4 openssl@3
link_archive "libwebp.a" "libwebp" webp
link_archive "libsharpyuv.a" "libwebp" webp
link_archive "libpcre2-8.a" "libpcre2-8" pcre2
link_archive "libgc.a" "bdw-gc" bdw-gc

shards build --release --no-debug --link-flags="-Wl,-search_paths_first -L$STATIC_DIR"

echo "Checking dynamic library dependencies..."
OTOOL_OUT="$(otool -L bin/facet)"
printf '%s\n' "$OTOOL_OUT"
if printf '%s\n' "$OTOOL_OUT" | grep -E '(/opt/homebrew|/usr/local)' >/dev/null 2>&1; then
  echo "Error: bin/facet still links against non-system libraries" >&2
  exit 1
fi

./bin/facet --version
