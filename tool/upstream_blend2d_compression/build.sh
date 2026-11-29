#!/bin/sh
# Builds tool/upstream_blend2d_compression/compression_dump against an
# upstream Blend2D checkout (static Release library, no JIT - the compression
# and unicode code does not depend on it). The test data is then written by
#
#   dart run tool/gen_blend2d_compression_data.dart <build-dir>/compression_dump
#
# Usage (from the repository root):
#
#   tool/upstream_blend2d_compression/build.sh <blend2d-src> <build-dir>
#
# <blend2d-src> is the upstream source tree (blend2d-master) and <build-dir> a
# scratch directory. With BLEND2D_TEST=1 the upstream unit test runner
# (bl_test_runner) is built too, to run upstream's own compression and
# unicode tests: bl_test_runner '--run-compression*' '--run-unicode*'.
set -e

SRC="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"

TEST=OFF
if [ "$BLEND2D_TEST" = "1" ]; then TEST=ON; fi

mkdir -p "$OUT/lib"
cmake -S "$SRC" -B "$OUT/lib" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DBLEND2D_STATIC=ON -DBLEND2D_NO_JIT=ON -DBLEND2D_TEST=$TEST > "$OUT/cmake.log"
cmake --build "$OUT/lib" > "$OUT/build.log"

clang++ -std=c++17 -O2 -DBL_STATIC -I"$SRC" \
  "$HERE/compression_dump.cpp" "$OUT/lib/libblend2d.a" -lpthread \
  -o "$OUT/compression_dump"
