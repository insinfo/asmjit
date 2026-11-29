#!/bin/sh
# Builds tool/upstream_func/func_dump and args_dump against an upstream
# asmjit checkout and writes test/data/upstream_func.txt and
# test/data/upstream_args.txt (compared by test/asmjit/upstream_func_test.dart
# and test/asmjit/upstream_args_test.dart), and
# test/data/upstream_args_deviations.txt: the cases that upstream with
# deviations.patch (the port's fixes of proven upstream bugs, see
# tool/upstream_repro/func_args_bugs.cpp) prints differently:
#
#   tool/upstream_func/build.sh <asmjit-src> <build-dir>
#
# The output does not depend on the host (the environments are set
# explicitly), so the native build is used.
set -e

SRC="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$OUT/lib"
cmake -S "$SRC" -B "$OUT/lib" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON > "$OUT/cmake.log"
cmake --build "$OUT/lib" -j 8 > "$OUT/build.log"
clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" "$HERE/func_dump.cpp" "$OUT/lib/libasmjit.a" -o "$OUT/func_dump"
clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" "$HERE/args_dump.cpp" "$OUT/lib/libasmjit.a" -o "$OUT/args_dump"

# Upstream with the port's deviations.
rm -rf "$OUT/fixed-src"
mkdir -p "$OUT/fixed-src" "$OUT/fixed-lib"
cp -R "$SRC/asmjit" "$SRC/asmjit-testing" "$SRC/CMakeLists.txt" "$OUT/fixed-src/"
patch -s -d "$OUT/fixed-src" -p0 < "$HERE/deviations.patch"
cmake -S "$OUT/fixed-src" -B "$OUT/fixed-lib" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON > "$OUT/cmake-fixed.log"
cmake --build "$OUT/fixed-lib" -j 8 > "$OUT/build-fixed.log"
clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$OUT/fixed-src" "$HERE/args_dump.cpp" "$OUT/fixed-lib/libasmjit.a" -o "$OUT/args_dump_fixed"

{
  echo "# FuncDetail/FuncFrame/CallConv of upstream (tool/upstream_func/func_dump.cpp); do not edit."
  "$OUT/func_dump"
} > "$HERE/../../test/data/upstream_func.txt"

{
  echo "# Arguments shuffling (FuncArgsContext + emit_args_assignment) of upstream (tool/upstream_func/args_dump.cpp); do not edit."
  "$OUT/args_dump" 1000
} > "$HERE/../../test/data/upstream_args.txt"

"$OUT/args_dump" 1000 > "$OUT/args_up.txt"
"$OUT/args_dump_fixed" 1000 > "$OUT/args_fixed.txt"
{
  echo "# The cases of test/data/upstream_args.txt that upstream with tool/upstream_func/deviations.patch (the port's deviations) prints differently (tool/upstream_func/args_deviations.py); do not edit."
  python3 "$HERE/args_deviations.py" "$OUT/args_up.txt" "$OUT/args_fixed.txt"
} > "$HERE/../../test/data/upstream_args_deviations.txt"
