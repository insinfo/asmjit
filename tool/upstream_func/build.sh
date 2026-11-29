#!/bin/sh
# Builds tool/upstream_func/func_dump and args_dump against an upstream
# asmjit checkout and writes test/data/upstream_func.txt and
# test/data/upstream_args.txt (compared by test/asmjit/upstream_func_test.dart
# and test/asmjit/upstream_args_test.dart):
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

{
  echo "# FuncDetail/FuncFrame/CallConv of upstream (tool/upstream_func/func_dump.cpp); do not edit."
  "$OUT/func_dump"
} > "$HERE/../../test/data/upstream_func.txt"

{
  echo "# Arguments shuffling (FuncArgsContext + emit_args_assignment) of upstream (tool/upstream_func/args_dump.cpp); do not edit."
  "$OUT/args_dump" 1000
} > "$HERE/../../test/data/upstream_args.txt"
