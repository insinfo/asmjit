#!/bin/sh
# Builds tool/upstream_ujit/x86_dump against an x86_64 upstream asmjit build
# and compares the UniCompiler x86 listings of upstream and the port for every
# CPU profile and vector width (see run_x86.py).
#
#   tool/upstream_ujit/build_x86.sh <asmjit-src> <libasmjit.a> <out-dir> [profile:width ...]
#
# <libasmjit.a> is an x86_64 static Release build of <asmjit-src> (cmake
# -DASMJIT_STATIC=ON, with -DCMAKE_OSX_ARCHITECTURES=x86_64 on Apple
# Silicon, where the dump runs under Rosetta). Writes
# <out-dir>/{up,port,diff}_<profile>_<width>.txt and prints a summary per
# run. Run from the repository root.
set -e

SRC="$1"
LIB="$2"
OUT="$3"
shift 3
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$OUT"
python3 "$HERE/gen_names.py" "$SRC/asmjit/ujit/uniop.h" x86 > "$OUT/uniop_names.h"
clang++ -arch x86_64 -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" -I"$OUT" \
  "$HERE/x86_dump.cpp" "$LIB" -o "$OUT/x86_dump"

python3 "$HERE/run_x86.py" "$OUT/x86_dump" "$OUT" "$@"
