#!/bin/sh
# Builds tool/upstream_compiler/compiler_logs against an upstream asmjit
# checkout and prints the final assembly of the upstream compiler tests.
#
#   tool/upstream_compiler/build.sh <asmjit-src> <build-dir>
#
# <asmjit-src> is the upstream source tree (asmjit-master) and <build-dir> a
# scratch directory (upstream is configured there as a static Release
# library, once for x86_64 and once for arm64). The x86 logs come from the
# x86_64 build (asmjit_test_compiler_x86.cpp only defines AllocArgsVec and
# FuncCallSIMD on x86 hosts; on Apple Silicon it runs under Rosetta), the
# AArch64 logs from the arm64 build; ujit_logs.cpp prints a few UniCompiler
# functions the same way. The outputs are
# <build-dir>/compiler_<config>.txt, which tool/gen_compiler_logs.dart copies
# to test/data/asmjit_compiler_<config>.txt.
#
# regalloc_logs.cpp prints the functions of asmjit_bench_regalloc.cpp
# (<build-dir>/regalloc_<config>.txt, 150 MB for x64 up to complexity
# 65536), which tool/gen_bench_regalloc_logs.dart stores in
# test/data/asmjit_bench_regalloc.txt.
#
# The 32-bit x86 logs (x86-linux, x86-win) need a 32-bit build, which macOS
# cannot make: run build_win32.bat (MSVC x86) on Windows and copy its
# compiler_x86-*.txt and compiler_ra-x86-*.txt files to <build-dir>.
set -e

SRC="$1"
OUT="$2"
HERE="$(cd "$(dirname "$0")" && pwd)"

build() {
  mkdir -p "$OUT/lib-$1"
  cmake -S "$SRC" -B "$OUT/lib-$1" -DCMAKE_BUILD_TYPE=Release -DASMJIT_STATIC=ON \
    -DCMAKE_OSX_ARCHITECTURES="$1" > "$OUT/cmake-$1.log"
  cmake --build "$OUT/lib-$1" -j 8 > "$OUT/build-$1.log"
  clang++ -arch "$1" -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" \
    "$HERE/compiler_logs.cpp" "$OUT/lib-$1/libasmjit.a" -o "$OUT/compiler_logs-$1"
  clang++ -arch "$1" -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" \
    "$HERE/ujit_logs.cpp" "$OUT/lib-$1/libasmjit.a" -o "$OUT/ujit_logs-$1"
  clang++ -arch "$1" -std=c++17 -O1 -DASMJIT_STATIC -I"$SRC" \
    "$HERE/regalloc_logs.cpp" "$OUT/lib-$1/libasmjit.a" -o "$OUT/regalloc_logs-$1"
}

build x86_64
build arm64

arch -x86_64 "$OUT/compiler_logs-x86_64" x64-sysv > "$OUT/compiler_x64-sysv.txt"
arch -x86_64 "$OUT/compiler_logs-x86_64" x64-win > "$OUT/compiler_x64-win.txt"
arch -arm64 "$OUT/compiler_logs-arm64" a64-linux > "$OUT/compiler_a64-linux.txt"
arch -arm64 "$OUT/compiler_logs-arm64" a64-apple > "$OUT/compiler_a64-apple.txt"

# The register allocator's debug output and annotations.
arch -x86_64 "$OUT/compiler_logs-x86_64" x64-sysv ra-debug > "$OUT/compiler_ra-x64-sysv.txt"
arch -x86_64 "$OUT/compiler_logs-x86_64" x64-win ra-debug > "$OUT/compiler_ra-x64-win.txt"
arch -arm64 "$OUT/compiler_logs-arm64" a64-linux ra-debug > "$OUT/compiler_ra-a64-linux.txt"

# UniCompiler is built for the host architecture of the library only.
arch -x86_64 "$OUT/ujit_logs-x86_64" x64-sse2 > "$OUT/compiler_ujit-x64-sse2.txt"
arch -x86_64 "$OUT/ujit_logs-x86_64" x64-avx2 > "$OUT/compiler_ujit-x64-avx2.txt"
arch -arm64 "$OUT/ujit_logs-arm64" a64 > "$OUT/compiler_ujit-a64.txt"

# The functions of asmjit_bench_regalloc.cpp (as the bench, up to complexity
# 65536; with the register allocator's debug output up to 256).
arch -x86_64 "$OUT/regalloc_logs-x86_64" x64-sysv 65536 > "$OUT/regalloc_x64-sysv.txt"
arch -x86_64 "$OUT/regalloc_logs-x86_64" x64-win 65536 > "$OUT/regalloc_x64-win.txt"
arch -arm64 "$OUT/regalloc_logs-arm64" a64-linux 65536 > "$OUT/regalloc_a64-linux.txt"
arch -x86_64 "$OUT/regalloc_logs-x86_64" x64-sysv 256 ra-debug > "$OUT/regalloc_ra-x64-sysv.txt"
arch -x86_64 "$OUT/regalloc_logs-x86_64" x64-win 256 ra-debug > "$OUT/regalloc_ra-x64-win.txt"
arch -arm64 "$OUT/regalloc_logs-arm64" a64-linux 256 ra-debug > "$OUT/regalloc_ra-a64-linux.txt"
