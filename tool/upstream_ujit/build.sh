#!/bin/sh
# Builds tool/upstream_ujit/a64_dump against an upstream asmjit build and
# diffs the UniCompiler A64 listings of upstream and the port.
#
#   tool/upstream_ujit/build.sh <asmjit-src> <libasmjit.a> <out-dir>
#
# <libasmjit.a> is an arm64 static Release build of <asmjit-src> (cmake
# -DASMJIT_STATIC=ON). Writes <out-dir>/cases.txt, <out-dir>/upstream.txt,
# <out-dir>/port.txt and prints the diff. Run from the repository root.
set -e

SRC="$1"
LIB="$2"
OUT="$3"
HERE="$(cd "$(dirname "$0")" && pwd)"

mkdir -p "$OUT"
python3 "$HERE/gen_names.py" "$SRC/asmjit/ujit/uniop.h" > "$OUT/uniop_names.h"
clang++ -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" -I"$OUT" \
  "$HERE/a64_dump.cpp" "$LIB" -o "$OUT/a64_dump"

dart run "$HERE/a64_listing.dart" --cases "$OUT/cases.txt"
"$OUT/a64_dump" "$OUT/cases.txt" > "$OUT/upstream.txt"
dart run "$HERE/a64_listing.dart" "$OUT/cases.txt" > "$OUT/port.txt"
diff "$OUT/upstream.txt" "$OUT/port.txt" > "$OUT/diff.txt" || true
echo "cases: $(grep -c '^===' "$OUT/upstream.txt"), differing lines: $(grep -c '^[<>]' "$OUT/diff.txt" || true)"
