#!/bin/sh
# Builds tool/upstream_ujit/suite_dump (upstream's UniCompiler test suite
# functions, final assembly) against an upstream asmjit build and compares it
# with the port (see run_suite.py).
#
#   tool/upstream_ujit/build_suite.sh <asmjit-src> <libasmjit.a> <x86|a64> <out-dir> [profile:width ...]
#
# <libasmjit.a> is a static Release build of <asmjit-src> (cmake
# -DASMJIT_STATIC=ON): x86_64 for `x86` (-DCMAKE_OSX_ARCHITECTURES=x86_64 on
# Apple Silicon, where the dump runs under Rosetta), arm64 for `a64`. Then
# `dart run tool/gen_ujit_suite_logs.dart <out-dir>` refreshes the logs of
# test/data/ujit_suite_*.txt. Run from the repository root.
set -e

SRC="$1"
LIB="$2"
ARCH="$3"
OUT="$4"
shift 4
HERE="$(cd "$(dirname "$0")" && pwd)"
T="$SRC/asmjit-testing/tests"

mkdir -p "$OUT"
python3 "$HERE/gen_names.py" "$SRC/asmjit/ujit/uniop.h" "$ARCH" > "$OUT/uniop_names.h"
if [ "$ARCH" = "x86" ]; then
  clang++ -arch x86_64 -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" -mavx2 -mfma \
    -c "$T/asmjit_test_unicompiler_avx2fma.cpp" -o "$OUT/avx2fma.o"
  clang++ -arch x86_64 -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" -I"$OUT" \
    "$HERE/suite_dump.cpp" "$T/asmjit_test_unicompiler_sse2.cpp" "$T/broken.cpp" \
    "$OUT/avx2fma.o" "$LIB" -o "$OUT/suite_dump"
else
  clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" -I"$OUT" \
    "$HERE/suite_dump.cpp" "$T/broken.cpp" "$LIB" -o "$OUT/suite_dump"
fi

python3 "$HERE/run_suite.py" "$OUT/suite_dump" "$OUT" "$ARCH" "$@"
