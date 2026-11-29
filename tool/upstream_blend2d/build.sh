#!/bin/sh
# Builds upstream Blend2D (static, Release, with asmjit taken from
# referencias/asmjit-master) and the dump programs tool/upstream_blend2d/*.cpp
# into a scratch directory. See tool/upstream_blend2d/README.md.
#
#   tool/upstream_blend2d/build.sh <build-dir> [arm64|x86_64] [<blend2d-src> [<asmjit-src>]]
#
# - <build-dir>: scratch directory (created). The library is configured in
#   <build-dir>/lib (cmake, BLEND2D_STATIC=ON, BLEND2D_TEST=ON so that
#   upstream's own unit-test runner `bl_test_runner` is built too) and every
#   tool/upstream_blend2d/<name>.cpp becomes <build-dir>/<name>.
# - arch: defaults to the host. On macOS it sets CMAKE_OSX_ARCHITECTURES and
#   clang's -arch, so on Apple Silicon `x86_64` builds the Rosetta variant
#   (x86_64 executables run under Rosetta automatically).
# - Sources default to referencias/blend2d-master and referencias/asmjit-master
#   of the main checkout (they are untracked; never copy them into the repo).
#
# Set ONLY="<name> <name>..." (basenames without .cpp) to compile only those
# programs (the library build is incremental, so re-running is cheap).
#
# Everything (library and dumps) is compiled with -ffp-contract=off: clang
# fuses a*b+c into FMA on arm64 by default, which Dart never does (and the
# x86_64 baseline can't), so arm64 and x86_64 results would differ.
#
# The dump programs include upstream's private headers (blend2d/core/*_p.h,
# blend2d/support/*_p.h), so they are compiled with the same defines as the
# library and -I<blend2d-src> -I<asmjit-src>.
set -e

OUT="$1"
ARCH="${2:-$(uname -m)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
REFS="$REPO/referencias"
if [ ! -d "$REFS/blend2d-master" ]; then
  # Worktrees (.claude/worktrees/<name>) read the main checkout's copy.
  COMMON="$(git -C "$REPO" rev-parse --path-format=absolute --git-common-dir)"
  REFS="$(dirname "$COMMON")/referencias"
fi
B2D="${3:-$REFS/blend2d-master}"
AJ="${4:-$REFS/asmjit-master}"

if [ -z "$OUT" ]; then
  echo "usage: $0 <build-dir> [arm64|x86_64] [<blend2d-src> [<asmjit-src>]]" >&2
  exit 2
fi
if [ "$ARCH" = "aarch64" ]; then
  ARCH=arm64
fi

CMAKE_ARCH=""
ARCH_FLAGS=""
if [ "$(uname -s)" = "Darwin" ]; then
  CMAKE_ARCH="-DCMAKE_OSX_ARCHITECTURES=$ARCH"
  ARCH_FLAGS="-arch $ARCH"
fi

mkdir -p "$OUT/lib"
OUT="$(cd "$OUT" && pwd)"
echo "blend2d: $B2D"
echo "asmjit:  $AJ"
cmake -S "$B2D" -B "$OUT/lib" -DCMAKE_BUILD_TYPE=Release \
  -DBLEND2D_STATIC=ON -DBLEND2D_TEST=ON -DASMJIT_DIR="$AJ" $CMAKE_ARCH \
  -DCMAKE_CXX_FLAGS=-ffp-contract=off \
  > "$OUT/cmake.log"
cmake --build "$OUT/lib" -j 8 --target blend2d bl_test_runner \
  > "$OUT/build.log"

LIBS="$OUT/lib/libblend2d.a"
EXTRA=""
if [ "$(uname -s)" = "Linux" ]; then
  EXTRA="-lpthread -lrt -ldl"
fi

n=0
for src in "$HERE"/*.cpp; do
  [ -f "$src" ] || continue
  name="$(basename "$src" .cpp)"
  if [ -n "$ONLY" ]; then
    case " $ONLY " in
      *" $name "*) ;;
      *) continue ;;
    esac
  fi
  clang++ -std=c++17 -O1 $ARCH_FLAGS -ffp-contract=off -fno-exceptions -fno-rtti \
    -DBL_STATIC -DASMJIT_STATIC -DASMJIT_NO_FOREIGN -DASMJIT_NO_STDCXX \
    -DASMJIT_ABI_NAMESPACE=abi_bl \
    -I"$B2D" -I"$AJ" "$src" $LIBS $EXTRA -o "$OUT/$name"
  n=$((n + 1))
done
echo "built libblend2d.a, bl_test_runner and $n dump programs into $OUT ($ARCH)"
