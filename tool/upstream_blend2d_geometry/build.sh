#!/bin/sh
# Builds upstream Blend2D (static, Release, no JIT, -ffp-contract=off) and
# tool/upstream_blend2d_geometry/geometry_dump, which records what upstream's
# matrix, Bezier, path and stroker code returns. Then run
#
#   dart run tool/gen_blend2d_geometry_data.dart <build-dir>/geometry_dump
#
# to (re)write test/data/blend2d_geometry_*.txt.
#
#   tool/upstream_blend2d_geometry/build.sh <blend2d-src> <asmjit-src> <build-dir> [<arch>]
#
# <blend2d-src> is the upstream source tree (blend2d-master), <asmjit-src>
# asmjit-master (only its headers are used with BLEND2D_NO_JIT), <build-dir>
# a scratch directory and <arch> an optional macOS architecture (arm64 or
# x86_64, the latter runs under Rosetta; the SSE2 matrix functions are used
# there). macOS only: the dump interposes libm through libSystem.
#
# -ffp-contract=off: Blend2D's `madd()` is a plain multiply-add but clang
# fuses `a * b + c` into FMA on arm64 by default; the Dart port (like the C
# source) never fuses.
set -e

SRC="$1"
ASMJIT="$2"
OUT="$3"
ARCH="${4:-$(uname -m)}"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$OUT/lib"
cmake -S "$SRC" -B "$OUT/lib" -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DBLEND2D_STATIC=ON -DBLEND2D_NO_JIT=ON -DASMJIT_DIR="$ASMJIT" \
  -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
  -DCMAKE_CXX_FLAGS="-ffp-contract=off" > "$OUT/cmake.log"
cmake --build "$OUT/lib" > "$OUT/build.log"

clang++ -arch "$ARCH" -std=c++17 -O1 -ffp-contract=off -fno-builtin \
  -DBL_STATIC -DBL_BUILD_NO_JIT -DNDEBUG -I"$SRC" -I"$ASMJIT/src" \
  "$HERE/geometry_dump.cpp" "$OUT/lib/libblend2d.a" -o "$OUT/geometry_dump"
