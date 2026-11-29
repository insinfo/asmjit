#!/bin/sh
# Builds upstream asmtk against upstream asmjit, runs the upstream asmtk tests
# and prints what upstream asmtk encodes for the instruction texts logged by
# upstream asmjit (test/data/asmjit_formatter_{x64,x86}.txt).
#
#   tool/upstream_asmtk/build.sh <asmjit-src> <asmtk-src> <build-dir>
#
# <asmjit-src> and <asmtk-src> are the upstream source trees (asmjit-master,
# asmtk-master) and <build-dir> a scratch directory (asmjit is configured
# there as a static Release library; asmtk is compiled with it). The outputs
# are <build-dir>/asmtk_{x64,x86}.tsv (the instruction texts),
# <build-dir>/asmtk_tokens.tsv (the tokens of test/data/asmtk_extra_texts.txt),
# <build-dir>/x86cmd_{x64,x86}.txt (the output of asmtk_test_x86cmd for the
# session test/data/asmtk_x86cmd_session.txt) and
# <build-dir>/asmtk_test_x86handler.log, which tool/gen_asmtk_goldens.dart
# copies to test/data. The upstream asmtk_test_x86parser must pass (its log,
# <build-dir>/asmtk_test_x86parser.log, ends with "All 850 tests passed!").
# Upstream asmtk only parses x86 and x86-64 (its parser is x86-specific), so
# there is no AArch64 output.
set -e

SRC="$1"
TK="$2"
OUT="$3"
HERE="$(cd "$(dirname "$0")" && pwd)"
DATA="$HERE/../../test/data"

mkdir -p "$OUT/lib" "$OUT/inc"
cmake -S "$SRC" -B "$OUT/lib" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON > "$OUT/cmake.log"
cmake --build "$OUT/lib" -j 8 > "$OUT/build.log"

# asmtk includes <asmjit/...>; its own headers are included as <asmtk/...>.
CXX="clang++ -std=c++17 -O1 -DASMJIT_STATIC -DASMTK_STATIC -I$SRC -I$TK/src"
TKSRC="$TK/src/asmtk/asmparser.cpp $TK/src/asmtk/asmtokenizer.cpp"

$CXX "$HERE/asmtk_goldens.cpp" $TKSRC "$OUT/lib/libasmjit.a" -o "$OUT/asmtk_goldens"
$CXX "$TK/test/asmtk_test_x86parser.cpp" $TKSRC "$OUT/lib/libasmjit.a" -o "$OUT/asmtk_test_x86parser"
$CXX "$TK/test/asmtk_test_x86handler.cpp" $TKSRC "$OUT/lib/libasmjit.a" -o "$OUT/asmtk_test_x86handler"

$CXX "$TK/test/asmtk_test_x86cmd.cpp" $TKSRC "$OUT/lib/libasmjit.a" -o "$OUT/asmtk_test_x86cmd"

"$OUT/asmtk_test_x86parser" --only-failures > "$OUT/asmtk_test_x86parser.log"
"$OUT/asmtk_test_x86handler" > "$OUT/asmtk_test_x86handler.log"

# A session of the command-line encoder (test/data/asmtk_x86cmd_session.txt) per architecture.
for a in x64 x86; do
  "$OUT/asmtk_test_x86cmd" --arch=$a --base=1000 < "$DATA/asmtk_x86cmd_session.txt" > "$OUT/x86cmd_$a.txt"
done

# The texts of test/data/asmtk_extra_texts.txt and of both logs
# (FormatFlags::kNone and the flags with machine code, hex immediates and
# aliases), each once, in file order.
for a in x64 x86; do
  { cat "$DATA/asmtk_extra_texts.txt"
    grep -v '^#' "$DATA/asmjit_formatter_$a.txt" | awk -F '\t' '{ print $3; print $4 }'
  } | awk '!seen[$0]++' > "$OUT/texts_$a.txt"
  "$OUT/asmtk_goldens" $a < "$OUT/texts_$a.txt" > "$OUT/asmtk_$a.tsv"
done

# The tokens of the extra texts.
"$OUT/asmtk_goldens" tokens < "$DATA/asmtk_extra_texts.txt" > "$OUT/asmtk_tokens.tsv"
