# Upstream Blend2D builds for validating the Dart port

The Dart port of Blend2D (`lib/src/blend2d`) is validated against upstream
Blend2D compiled from `referencias/blend2d-master` (with asmjit from
`referencias/asmjit-master`; both are untracked copies in the main checkout,
never copy them into the repository).

## Building

    tool/upstream_blend2d/build.sh <build-dir> [arm64|x86_64]

- Configures upstream with cmake (`BLEND2D_STATIC=ON`, `BLEND2D_TEST=ON`,
  Release) in `<build-dir>/lib` and builds `libblend2d.a` (asmjit is
  embedded) and upstream's unit test runner `<build-dir>/lib/bl_test_runner`
  (`--list`, `--run-<name>`; useful to check a ported `*_test.cpp`).
- Compiles every `tool/upstream_blend2d/*.cpp` into `<build-dir>/<name>`.
  The programs may include upstream's private headers (`*_p.h`); they are
  compiled with the library's defines.
- On macOS the second argument selects the architecture
  (`CMAKE_OSX_ARCHITECTURES` / `-arch`): on Apple Silicon `x86_64` gives the
  Rosetta build (x86_64 SIMD code paths). The default is the host.
- Blend2D and asmjit sources can be overridden with a third and fourth
  argument.

A build takes about a minute (arm64) and needs cmake and clang.

## Dump programs and test data

Each `<name>_dump.cpp` prints what upstream computes for a set of cases
(one case per line, plain text). `dart run tool/gen_blend2d_data.dart
<build-dir> [<name>...]` runs them and writes `test/data/blend2d_<name>.txt`;
the Dart tests in `test/blend2d/` recompute every line with the port and
require identical output. Outputs must not depend on the host or on the
build's architecture (check by generating with both arm64 and x86_64
builds: the files must be identical).

Conventions for dumps:

- Print integers in hex or decimal, floats as their bit patterns (`%08X` of
  the float bits, `%016llX` of doubles) so that comparisons are exact.
- Use deterministic inputs (fixed tables or a simple LCG implemented the
  same way in the Dart test) and keep files small (a few hundred KB at
  most).
- One `=== <case>` header line per group helps to locate differences.
