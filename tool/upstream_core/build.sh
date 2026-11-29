#!/bin/sh
# Builds tool/upstream_core/core_dump against an upstream asmjit checkout and
# writes test/data/upstream_core.txt: what upstream's core APIs return for
# the cases of test/asmjit/upstream_core_test.dart (error strings, Imm,
# ConstPool layouts, AArch64 instruction names, CodeHolder sections and
# relocation). Nothing depends on the host, so any host works.
#
#   tool/upstream_core/build.sh <asmjit-src> <build-dir>
#
# <asmjit-src> is the upstream source tree (asmjit-master) and <build-dir> a
# scratch directory (upstream is configured there as a static Release
# library). Run from the repository root.
set -e

SRC="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$OUT/lib"
cmake -S "$SRC" -B "$OUT/lib" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON > "$OUT/cmake.log"
cmake --build "$OUT/lib" -j 8 > "$OUT/build.log"

clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" \
  "$HERE/core_dump.cpp" "$OUT/lib/libasmjit.a" -o "$OUT/core_dump"
: > test/data/upstream_core.txt
for c in errors imm a64_builder_doubles constpool builder_const_pool_x64 \
         builder_const_pool_a64 a64_names environment types codeholder_x64 \
         codeholder_addrtab_far codeholder_addrtab_near codeholder_order \
         codeholder_a64; do
  "$OUT/core_dump" $c >> test/data/upstream_core.txt
done
