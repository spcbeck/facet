#!/usr/bin/env sh
set -eu

FORCE=0
if [ "${1:-}" = "--force" ]; then
  FORCE=1
fi

SCRIPT_PATH="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
EXT_DIR="$(cd "$(dirname "$0")" && pwd)/meshoptimizer"
CXX="${CXX:-$(command -v clang++ || command -v c++ || echo g++)}"

cd "$EXT_DIR"

if [ "$FORCE" -eq 0 ] && [ -f libmeshoptimizer.a ]; then
  NEWER="$(find . "$SCRIPT_PATH" -maxdepth 1 \( -name '*.cpp' -o -name '*.h' -o -name 'build_meshopt.sh' \) -newer libmeshoptimizer.a 2>/dev/null || true)"
  if [ -z "$NEWER" ]; then
    echo "Up to date: $EXT_DIR/libmeshoptimizer.a"
    exit 0
  fi
fi

rm -f ./*.o ./libmeshoptimizer.a

SRCS="allocator.cpp indexgenerator.cpp simplifier.cpp vcacheoptimizer.cpp overdrawoptimizer.cpp vfetchoptimizer.cpp vertexcodec.cpp indexcodec.cpp vertexfilter.cpp quantization.cpp"
OBJS=""
for f in $SRCS; do
  obj="${f%.cpp}.o"
  "$CXX" -O3 -std=c++11 -fPIC -c "$f" -o "$obj"
  OBJS="$OBJS $obj"
done

# shellcheck disable=SC2086
ar rcs libmeshoptimizer.a $OBJS
echo "Built $EXT_DIR/libmeshoptimizer.a"
