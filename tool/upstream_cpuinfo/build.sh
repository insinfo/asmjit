#!/bin/sh
# Builds the upstream CpuInfo programs used to validate the port of
# asmjit/core/cpuinfo.h/.cpp (lib/src/asmjit/runtime/cpuinfo.dart):
#
#   tool/upstream_cpuinfo/build.sh <asmjit-src> <build-dir> [<clang -arch>]
#
# - cpuinfo_dump: prints `CpuInfo::host()` (every field, the features with
#   `Formatter::format_feature()`, the hints and format_feature() of all
#   ids); compare its output with `dart run tool/print_host_info.dart --dump`
#   (they must be identical). On macOS pass `x86_64` as the third argument
#   to build the Rosetta variant (run it with `arch -x86_64`).
# - cpuinfo_internals: includes upstream cpuinfo.cpp and prints its static
#   helpers (brand simplification, ARMv8/ARMv9 baselines, the Apple family
#   matrix, the Apple sysctl path); test/data/upstream_cpuinfo.txt is its
#   output (x86_64 and arm64 builds) plus the format_feature lines.
#
# Windows (MSVC, from a "x64 Native Tools" prompt, or "x86" for 32-bit):
#   cmake -S <asmjit-src> -B <build-dir> -DASMJIT_STATIC=ON
#   cmake --build <build-dir> --config Release
#   cl /MD /std:c++17 /O1 /EHsc /DASMJIT_STATIC /I<asmjit-src> cpuinfo_dump.cpp
#      <build-dir>\Release\asmjit.lib
set -e

SRC="$1"
OUT="$2"
ARCH="${3:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"

ARCH_FLAGS=""
CMAKE_ARCH=""
if [ -n "$ARCH" ]; then
  ARCH_FLAGS="-arch $ARCH"
  CMAKE_ARCH="-DCMAKE_OSX_ARCHITECTURES=$ARCH"
fi

mkdir -p "$OUT/lib"
cmake -S "$SRC" -B "$OUT/lib" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON $CMAKE_ARCH > "$OUT/cmake.log"
cmake --build "$OUT/lib" -j 8 > "$OUT/build.log"

for p in cpuinfo_dump cpuinfo_internals; do
  clang++ -std=c++17 -O1 $ARCH_FLAGS -DASMJIT_STATIC -I"$SRC" \
    "$HERE/$p.cpp" "$OUT/lib/libasmjit.a" -o "$OUT/$p"
done
