#!/bin/sh
# Builds tool/upstream_codegen/dump_codegen against an upstream asmjit
# checkout and writes test/data/asmjit_bench_codegen.txt: the machine code
# the code generators of asmjit-testing/bench/asmjit_bench_codegen_*.cpp
# produce through the Assembler, the Builder and the Compiler (encoding does
# not depend on the host, so any host works).
#
#   tool/upstream_codegen/build.sh <asmjit-src> <build-dir>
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
  "$HERE/dump_codegen.cpp" "$OUT/lib/libasmjit.a" -o "$OUT/dump_codegen"
"$OUT/dump_codegen" > test/data/asmjit_bench_codegen.txt
