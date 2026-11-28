#!/bin/sh
# Builds tool/upstream_formatter/formatter_goldens against an upstream asmjit
# checkout and prints the upstream log text of the assembler tests.
#
#   tool/upstream_formatter/build.sh <asmjit-src> <build-dir>
#
# <asmjit-src> is the upstream source tree (asmjit-master) and <build-dir> a
# scratch directory (upstream is configured there as a static Release
# library). The outputs are <build-dir>/formatter_{x64,x86,a64}.tsv (the log
# of every assembler test case) and <build-dir>/emitter_logs.txt (the logs and
# node dumps of emitter_logs.cpp), which tool/gen_formatter_goldens.dart turns
# into test/data/asmjit_formatter_*.txt.
set -e

SRC="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$OUT/lib"
cmake -S "$SRC" -B "$OUT/lib" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON > "$OUT/cmake.log"
cmake --build "$OUT/lib" -j 8 > "$OUT/build.log"

T="$SRC/asmjit-testing/tests"
clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$HERE" -I"$SRC" \
  "$HERE/formatter_goldens.cpp" \
  "$T/asmjit_test_assembler_x64.cpp" \
  "$T/asmjit_test_assembler_x86.cpp" \
  "$T/asmjit_test_assembler_a64.cpp" \
  "$OUT/lib/libasmjit.a" -o "$OUT/formatter_goldens"

clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" \
  "$HERE/emitter_logs.cpp" "$OUT/lib/libasmjit.a" -o "$OUT/emitter_logs"
"$OUT/emitter_logs" > "$OUT/emitter_logs.txt"

for a in x64 x86 a64; do
  "$OUT/formatter_goldens" $a > "$OUT/formatter_$a.tsv"
done
