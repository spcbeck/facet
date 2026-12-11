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

SRCS="allocator.cpp indexgenerator.cpp simplifier.cpp vcacheoptimizer.cpp overdrawoptimizer.cpp vfetchoptimizer.cpp vertexcodec.cpp indexcodec.cpp vertexfilter.cpp quantization.cpp remesher.cpp clusterizer.cpp partition.cpp meshletutils.cpp spatialorder.cpp facet_clusterlod.cpp"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc 2>/dev/null || echo 4)"
printf '%s\n' $SRCS | xargs -n 1 -P "$JOBS" sh -c '
  f="$1"
  obj="${f%.cpp}.o"
  exec '"$CXX"' -O3 -std=c++17 -fPIC -c "$f" -o "$obj"
' sh

OBJS=""
for f in $SRCS; do
  OBJS="$OBJS ${f%.cpp}.o"
done

# shellcheck disable=SC2086
ar rcs libmeshoptimizer.a $OBJS
echo "Built $EXT_DIR/libmeshoptimizer.a"
