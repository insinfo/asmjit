#!/bin/sh
# Builds tool/upstream_blend2d_raster/raster_dump against upstream Blend2D
# built by tool/upstream_blend2d/build.sh (static, Release,
# -ffp-contract=off; the library is built first if <build-dir>/lib doesn't
# have it yet). Then run
#
#   dart run tool/gen_blend2d_raster_data.dart <build-dir>/raster_dump
#
# to (re)write test/data/blend2d_raster_*.txt.
#
#   tool/upstream_blend2d_raster/build.sh <build-dir> [arm64|x86_64]
#
# macOS only: the dump interposes libm through libSystem (the stroker's
# sin/cos/... results are recorded for the Dart tests to replay).
set -e

OUT="$1"
ARCH="${2:-$(uname -m)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
REFS="$REPO/referencias"
if [ ! -d "$REFS/blend2d-master" ]; then
  # Worktrees (.claude/worktrees/<name>) read the main checkout's copy.
  COMMON="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)"
  REFS="$(dirname "$COMMON")/referencias"
fi
B2D="$REFS/blend2d-master"
AJ="$REFS/asmjit-master"

if [ -z "$OUT" ]; then
  echo "usage: $0 <build-dir> [arm64|x86_64]" >&2
  exit 2
fi
if [ "$ARCH" = "aarch64" ]; then
  ARCH=arm64
fi

if [ ! -f "$OUT/lib/libblend2d.a" ]; then
  ONLY=none "$REPO/tool/upstream_blend2d/build.sh" "$OUT" "$ARCH"
fi
OUT="$(cd "$OUT" && pwd)"

clang++ -std=c++17 -O1 -arch "$ARCH" -ffp-contract=off -fno-exceptions \
  -fno-rtti -DBL_STATIC -DASMJIT_STATIC -DASMJIT_NO_FOREIGN \
  -DASMJIT_NO_STDCXX -DASMJIT_ABI_NAMESPACE=abi_bl -DNDEBUG \
  -I"$B2D" -I"$AJ" "$HERE/raster_dump.cpp" "$OUT/lib/libblend2d.a" \
  -o "$OUT/raster_dump"
# The benchmark is compiled with -O2 (the edge builder and the rasterizer
# are header-only templates instantiated in this translation unit).
clang++ -std=c++17 -O2 -arch "$ARCH" -ffp-contract=off -fno-exceptions \
  -fno-rtti -DBL_STATIC -DASMJIT_STATIC -DASMJIT_NO_FOREIGN \
  -DASMJIT_NO_STDCXX -DASMJIT_ABI_NAMESPACE=abi_bl -DNDEBUG \
  -I"$B2D" -I"$AJ" "$HERE/raster_bench.cpp" "$OUT/lib/libblend2d.a" \
  -o "$OUT/raster_bench"
echo "built $OUT/raster_dump and $OUT/raster_bench ($ARCH)"
