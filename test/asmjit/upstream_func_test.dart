// Calling conventions, function details and frames compared with upstream
// asmjit: test/data/upstream_func.txt is the output of
// tool/upstream_func/func_dump.cpp (CallConv::init() of every calling
// convention id for x86, x64 and AArch64 environments, FuncDetail::init()
// of a set of signatures and FuncFrame::init() + finalize() of three frame
// setups); this test prints the same text with the port
// (`FUNC_DUMP=<file>` writes it to a file).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:test/test.dart';

const _dataFile = 'test/data/upstream_func.txt';

final _envs = <String, Environment>{
  'x86-linux': const Environment(
      arch: Arch.x86,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'x86-win': const Environment(
      arch: Arch.x86,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc),
  'x64-sysv': const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'x64-win': const Environment(
      arch: Arch.x64,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc),
  'a64-linux': const Environment(
      arch: Arch.aarch64,
      platform: TargetPlatform.linux,
      platformABI: PlatformABI.gnu),
  'a64-apple': const Environment(
      arch: Arch.aarch64,
      platform: TargetPlatform.osx,
      platformABI: PlatformABI.darwin),
  'a64-win': const Environment(
      arch: Arch.aarch64,
      platform: TargetPlatform.windows,
      platformABI: PlatformABI.msvc),
};

const _callConvs = [
  CallConvId.cdecl,
  CallConvId.stdCall,
  CallConvId.fastCall,
  CallConvId.vectorCall,
  CallConvId.thisCall,
  CallConvId.regParm1,
  CallConvId.regParm2,
  CallConvId.regParm3,
  CallConvId.lightCall2,
  CallConvId.lightCall3,
  CallConvId.lightCall4,
  CallConvId.softFloat,
  CallConvId.hardFloat,
  CallConvId.x64SystemV,
  CallConvId.x64Windows,
];

const _noVa = FuncSignature.kNoVarArgs;

/// `kSigs` of func_dump.cpp: (return type, arguments, va index).
final _sigs = <(TypeId, List<TypeId>, int)>[
  (TypeId.void_, [], _noVa),
  (TypeId.int32, [TypeId.int32, TypeId.int32, TypeId.int32], _noVa),
  (
    TypeId.int8,
    [TypeId.int8, TypeId.uint8, TypeId.int16, TypeId.uint16],
    _noVa
  ),
  (TypeId.uint64, [TypeId.int64, TypeId.uint64, TypeId.int32], _noVa),
  (
    TypeId.intPtr,
    [
      TypeId.uintPtr, TypeId.intPtr, TypeId.uintPtr, TypeId.intPtr, //
      TypeId.uintPtr, TypeId.intPtr, TypeId.uintPtr, TypeId.intPtr,
      TypeId.uintPtr, TypeId.intPtr,
    ],
    _noVa
  ),
  (TypeId.float32, [TypeId.float32, TypeId.float32], _noVa),
  (
    TypeId.float64,
    [
      TypeId.float64, TypeId.int32, TypeId.float64, TypeId.int32, //
      TypeId.float64,
    ],
    _noVa
  ),
  (TypeId.float64, [for (var i = 0; i < 10; i++) TypeId.float64], _noVa),
  (
    TypeId.float32,
    [
      TypeId.int32, TypeId.float32, TypeId.int64, TypeId.float64, //
      TypeId.int8, TypeId.float32, TypeId.uint16, TypeId.float64,
      TypeId.int32, TypeId.float32,
    ],
    _noVa
  ),
  (
    TypeId.int32,
    [TypeId.uintPtr, TypeId.int32, TypeId.int32, TypeId.int32, TypeId.int32],
    1
  ),
  (
    TypeId.float64,
    [
      TypeId.uintPtr, TypeId.float64, TypeId.float64, TypeId.float64, //
      TypeId.float64,
    ],
    1
  ),
  (
    TypeId.int32,
    [
      TypeId.uintPtr, TypeId.int32, TypeId.float64, TypeId.int64, //
      TypeId.float32,
    ],
    2
  ),
  (TypeId.void_, [TypeId.uintPtr], 1),
  (TypeId.int32x4, [TypeId.int32x4, TypeId.int32x4], _noVa),
  (
    TypeId.float32x4,
    [
      TypeId.float32x4, TypeId.float64x2, TypeId.int32x4, //
      TypeId.float32x4, TypeId.float64x2,
    ],
    _noVa
  ),
  (TypeId.int32x8, [TypeId.int32x8, TypeId.uintPtr, TypeId.float32x8], _noVa),
  (TypeId.float32x16, [TypeId.int32x16, TypeId.float64x8], _noVa),
  (
    TypeId.int32x4,
    [TypeId.int32, TypeId.int32x4, TypeId.float64, TypeId.int32x4],
    1
  ),
  (
    TypeId.mmx64,
    [TypeId.mmx64, TypeId.mmx32, TypeId.int32, TypeId.mmx64, TypeId.mmx64],
    _noVa
  ),
  (
    TypeId.mask64,
    [TypeId.mask8, TypeId.mask16, TypeId.mask32, TypeId.mask64],
    _noVa
  ),
  (TypeId.float80, [TypeId.float80], _noVa),
  (
    TypeId.int64,
    [
      TypeId.int16, TypeId.int64, TypeId.int8, TypeId.int64, //
      TypeId.float32, TypeId.int64,
    ],
    _noVa
  ),
  (TypeId.int32x2, [TypeId.int32x2, TypeId.float32x2, TypeId.int32x1], _noVa),
];

/// The signatures whose frames func_dump.cpp prints.
const _frameSigs = {0, 1, 6, 9, 13, 21};

String _hex(int v) => (v & 0xFFFFFFFF).toRadixString(16).toUpperCase();

void _value(StringBuffer sb, FuncValue v) {
  if (!v.isInitialized) {
    sb.write(' -');
    return;
  }
  sb.write(' t${v.typeId.value}');
  if (v.isReg) sb.write(':r${v.fullRegType.value}.${v.regId}');
  if (v.isStack) sb.write(':s${v.stackOffset}');
  if (v.isIndirect) sb.write(':i');
}

const _groups = [RegGroup.gp, RegGroup.vec, RegGroup.mask, RegGroup.extra];

void _masks(StringBuffer sb, String name, int Function(RegGroup) f) =>
    sb.write(' $name=${_groups.map((g) => _hex(f(g))).join(',')}');

void _callConv(StringBuffer sb, CallConv cc) {
  sb.write(' id=${cc.id.value} strategy=${cc.strategy.value} '
      'flags=${_hex(cc.flags)} red=${cc.redZoneSize} '
      'spill=${cc.spillZoneSize} nat=${cc.naturalStackAlignment}');
  for (final g in _groups) {
    final order = [
      for (final id in cc.passedOrder(g))
        if (id != 0xFF) id
    ];
    sb.write(' g${g.value}=${cc.saveRestoreRegSize(g)}/'
        '${cc.saveRestoreAlignment(g)}/${order.join('.')}/'
        '${_hex(cc.passedRegs(g))}/${_hex(cc.preservedRegs(g))}');
  }
}

void _frame(StringBuffer sb, String name, FuncFrame f) {
  sb.write('  $name attr=${_hex(f.attributes)} sp=${f.spRegId} '
      'sa=${f.saRegId} red=${f.redZoneSize} spill=${f.spillZoneSize} '
      'nat=${f.naturalStackAlignment()} mindyn=${f.minDynamicAlignment()} '
      'callal=${f.callStackAlignment} localal=${f.localStackAlignment} '
      'finalal=${f.finalStackAlignment} cleanup=${f.calleeStackCleanup} '
      'call=${f.callStackSize} local=${f.localStackSize} '
      'final=${f.finalStackSize} localoff=${f.localStackOffset} '
      'da=${f.daOffset & 0xFFFFFFFF} '
      'saoffsp=${f.saOffsetFromSp & 0xFFFFFFFF} '
      'saoffsa=${f.saOffsetFromSa & 0xFFFFFFFF} adj=${f.stackAdjustment}');
  _masks(sb, 'dirty', f.dirtyRegs);
  _masks(sb, 'preserved', f.preservedRegs);
  _masks(sb, 'unavailable', f.unavailableRegs);
  sb.write(' srsize=${_groups.map(f.saveRestoreRegSize).join(',')} '
      'sralign=${_groups.map(f.saveRestoreAlignment).join(',')} '
      'pushpop=${f.pushPopSaveSize}@${f.pushPopSaveOffset} '
      'extra=${f.extraRegSaveSize}@${f.extraRegSaveOffset}\n');
}

/// `setup_frame()` of func_dump.cpp.
void _setupFrame(FuncFrame frame, int setup) {
  switch (setup) {
    case 1:
      frame
        ..addDirtyRegs(RegGroup.gp, frame.preservedRegs(RegGroup.gp))
        ..addDirtyRegs(RegGroup.vec, frame.preservedRegs(RegGroup.vec))
        ..setLocalStackSize(40)
        ..setLocalStackAlignment(16)
        ..setCallStackSize(24);
    case 2:
      frame
        ..setPreservedFP()
        ..setAvxEnabled()
        ..setAvxCleanup()
        ..addDirtyRegs(RegGroup.gp, frame.preservedRegs(RegGroup.gp) & 0x0F)
        ..setLocalStackSize(100)
        ..setLocalStackAlignment(64)
        ..setCallStackSize(8)
        ..setCallStackAlignment(32)
        ..addAttributes(FuncAttributes.kHasFuncCalls);
  }
}

/// The port's version of the output of func_dump.cpp.
List<String> _dump() {
  final out = <String>[];
  final sb = StringBuffer();
  for (final MapEntry(key: name, value: env) in _envs.entries) {
    for (final ccid in _callConvs) {
      final cc = CallConv();
      var err = cc.init(ccid, env);
      sb.write('cc $name ${ccid.value} err=${err.index}');
      if (err == AsmJitError.ok) _callConv(sb, cc);
      out.add('$sb');
      sb.clear();
      if (err != AsmJitError.ok) continue;

      for (var s = 0; s < _sigs.length; s++) {
        final (ret, args, vaIndex) = _sigs[s];
        final signature =
            FuncSignature(callConvId: ccid, vaIndex: vaIndex, retType: ret);
        for (final a in args) {
          signature.addArg(a);
        }

        final fd = FuncDetail();
        err = fd.init(signature, env);
        sb.write('fd $name ${ccid.value} $s err=${err.index}');
        if (err != AsmJitError.ok) {
          out.add('$sb');
          sb.clear();
          continue;
        }

        sb.write(' ret');
        for (var v = 0; v < Globals.kMaxValuePack; v++) {
          _value(sb, fd.ret(v));
        }
        for (var a = 0; a < fd.argCount; a++) {
          sb.write(' | a$a');
          for (var v = 0; v < Globals.kMaxValuePack; v++) {
            _value(sb, fd.arg(a, v));
          }
        }
        sb.write(' | stack=${fd.argStackSize} va=${fd.vaIndex}');
        _masks(sb, 'used', fd.usedRegs);
        sb.write(' ccid=${fd.callConv.id.value} '
            'ccflags=${_hex(fd.callConv.flags)}');
        out.add('$sb');
        sb.clear();

        if (!_frameSigs.contains(s)) continue;

        for (var setup = 0; setup < 3; setup++) {
          final frame = FuncFrame();
          err = frame.init(fd);
          if (err == AsmJitError.ok) {
            _setupFrame(frame, setup);
            err = frame.finalize();
          }
          if (err != AsmJitError.ok) {
            out.add('  frame$setup err=${err.index}');
            continue;
          }
          _frame(sb, 'frame$setup', frame);
          out.add('$sb'.substring(0, sb.length - 1));
          sb.clear();
        }
      }
    }
  }
  return out;
}

void main() {
  final expected = File(_dataFile)
      .readAsLinesSync()
      .where((l) => l.isNotEmpty && !l.startsWith('#'))
      .toList();
  final got = _dump();
  // `FUNC_DUMP=<file>` writes the port's text (to diff it with the data).
  final dumpFile = Platform.environment['FUNC_DUMP'];
  if (dumpFile != null) File(dumpFile).writeAsStringSync('${got.join('\n')}\n');

  // One test per calling convention of an environment (its `cc` line and
  // the `fd`/frame lines that follow).
  List<List<String>> split(List<String> lines) {
    final groups = <List<String>>[];
    for (final l in lines) {
      if (l.startsWith('cc ')) groups.add([]);
      groups.last.add(l);
    }
    return groups;
  }

  final want = split(expected);
  final have = split(got);
  test('same calling conventions', () {
    expect(have.map((g) => g.first.split(' err=').first),
        want.map((g) => g.first.split(' err=').first));
  });
  for (var i = 0; i < want.length && i < have.length; i++) {
    test(want[i].first.split(' err=').first, () {
      expect(have[i], want[i]);
    });
  }
}
