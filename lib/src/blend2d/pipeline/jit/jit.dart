// Port of blend2d/pipeline/jit (the JIT pipeline generator) built on top of
// the port of asmjit's UJIT (`UniCompiler`).
//
// The upstream sources are one namespace (`bl::Pipeline::JIT`) split into
// many files whose classes refer to each other (fill parts drive the
// composition part, which drives fetch parts, and all of them use the
// `FetchUtils` helpers); the port keeps one Dart library with one part per
// upstream file pair (`<name>_p.h` + `<name>.cpp` -> `<name>.dart`), so
// upstream's private members (`_init_part()`, `_func_end`...) keep their
// leading underscore and stay visible to the whole namespace.
//
// Naming: upstream names in lower camel case (`fetch_mask_a8_into_pa` ->
// `fetchMaskA8IntoPa`, `v_mask_proc_rgba32_vec` -> `vMaskProcRgba32Vec`);
// functions of the `FetchUtils` and `CompOpUtils` namespaces are top-level
// functions; static functions of a .cpp are library-private (`_name`).
// Operands that upstream leaves invalid (`Gp()`, `Vec()`, `pc->_gp_none`)
// are `null`. The code of `BL_JIT_ARCH_X86` / `BL_JIT_ARCH_A64` blocks is
// selected at run time with `pc.isX86Family` / `pc.isArm64`.

// ignore_for_file: non_constant_identifier_names

library;

import 'dart:ffi';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart' as ffi;

import 'package:asmjit/asmjit.dart';

import '../../core/compop.dart';
import '../../core/compopinfo.dart';
import '../../core/format.dart';
import '../../core/gradient.dart' show BLGradientLUT;
import '../../core/result.dart';
import '../../core/runtime.dart' show BLRuntimeCpuFeatures;
import '../../support/nativememory.dart';
import '../../tables/jittables.dart';
import '../pipedefs.dart' hide FetchUtils;
import '../piperuntime.dart';

part 'jitbase.dart';
part 'pipeprimitives.dart';
part 'pipelayout.dart';
part 'pipecompiler.dart';
part 'pipepart.dart';
part 'pipefunction.dart';
part 'pipecomposer.dart';
part 'pipedebug.dart';
part 'fetchpart.dart';
part 'fetchsolidpart.dart';
part 'fetchpixelptrpart.dart';
part 'fetchpatternpart.dart';
part 'fetchgradientpart.dart';
part 'fetchutilsbilinear.dart';
part 'fetchutilscoverage.dart';
part 'fetchutilsinlineloops.dart';
part 'fetchutilspixelaccess.dart';
part 'fetchutilspixelgather.dart';
part 'fillpart.dart';
part 'compoputils.dart';
part 'compoppart.dart';
part 'compoppart_rgba32.dart';
part 'pipegenruntime.dart';
part 'pipenative.dart';
