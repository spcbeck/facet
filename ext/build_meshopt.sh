#!/usr/bin/env sh
set -eu

EXT_DIR="$(cd "$(dirname "$0")" && pwd)/meshoptimizer"
CXX="${CXX:-$(command -v clang++ || command -v c++ || echo g++)}"

cd "$EXT_DIR"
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
