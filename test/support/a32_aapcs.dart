// The AAPCS cases cross-checked against clang: the locations of the
// arguments and return value of C functions for the hard-float (armhf) and
// soft-float (armel) procedure call standards. tool/gen_a32_aapcs_goldens.dart
// compiles the equivalent C functions with clang and records where clang
// reads each argument from (test/data/a32_aapcs_clang.txt);
// test/asmjit/a32_compiler_test.dart compares them with the A32
// FuncDetail.
import 'package:asmjit/asmjit.dart';

/// The type names of the cases: their [TypeId] and C type.
const Map<String, (TypeId, String)> a32AapcsTypes = {
  'i8': (TypeId.int8, 'signed char'),
  'u8': (TypeId.uint8, 'unsigned char'),
  'i16': (TypeId.int16, 'short'),
  'u16': (TypeId.uint16, 'unsigned short'),
  'i32': (TypeId.int32, 'int'),
  'u32': (TypeId.uint32, 'unsigned'),
  'i64': (TypeId.int64, 'long long'),
  'u64': (TypeId.uint64, 'unsigned long long'),
  'ptr': (TypeId.uintPtr, 'void*'),
  'f32': (TypeId.float32, 'float'),
  'f64': (TypeId.float64, 'double'),
};

/// The signatures (`arg,arg,... -> ret`).
const List<String> a32AapcsSignatures = [
  'i32 -> i32',
  'i32,i32,i32,i32,i32,i32 -> i32',
  'i8,u8,i16,u16,i8,u8,i16,u16 -> i8',
  'ptr,i32,ptr -> ptr',
  'i64 -> i64',
  'i32,i64 -> i64',
  'i32,i64,i32,i64 -> i64',
  'i64,i32,i64 -> u64',
  'i32,i32,i32,i64 -> i64',
  'i32,i32,i32,i32,i64,i32 -> i32',
  'f32 -> f32',
  'f64 -> f64',
  'f32,f32 -> f32',
  'f32,f64,f32 -> f32',
  'f32,f64,f32,f64,f32 -> f64',
  'f64,f32,f32,f64,f32 -> f64',
  'f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,'
      'f32,f32,f32 -> f32',
  'f64,f64,f64,f64,f64,f64,f64,f64,f64,f64 -> f64',
  'f32,f64,f64,f64,f64,f64,f64,f64,f32,f32 -> f32',
  'f64,f64,f64,f64,f64,f64,f64,f64,f32,f64,f32 -> f64',
  'f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f32,f64,f32 -> '
      'f32',
  'i32,f32,i32,f64,i64,f32 -> f64',
  'f64,i32,f32,i64,f64,i32,f32 -> f32',
  'i32,i32,i32,i32,f64,i32,f32 -> f64',
  'u64,f64,u32 -> u32',
];

/// The argument types of [signature].
List<String> a32AapcsArgs(String signature) {
  final args = signature.split(' -> ')[0];
  return args.isEmpty ? [] : args.split(',');
}

/// The return type of [signature].
String a32AapcsRet(String signature) => signature.split(' -> ')[1];

/// The [FuncSignature] of [signature].
FuncSignature a32AapcsFuncSignature(String signature) => FuncSignature.build(
    [for (final a in a32AapcsArgs(signature)) a32AapcsTypes[a]!.$1],
    a32AapcsTypes[a32AapcsRet(signature)]!.$1);

/// The environment of the hard-float ([hardFloat]) or soft-float standard.
Environment a32AapcsEnvironment(bool hardFloat) => Environment(
    arch: Arch.arm,
    platform: TargetPlatform.linux,
    platformABI: PlatformABI.gnu,
    floatABI: hardFloat ? FloatABI.hardFloat : FloatABI.softFloat);

String _valueText(FuncValue v) {
  if (v.isStack) return '[sp+${v.stackOffset}]';
  final prefix = switch (v.fullRegType) {
    RegType.vec32 => 's',
    RegType.vec64 => 'd',
    RegType.vec128 => 'q',
    _ => 'r',
  };
  return '$prefix${v.regId}';
}

String _packText(FuncValuePack pack) => [
      for (var i = 0; i < pack.count(); i++) _valueText(pack[i]),
    ].join(':');

/// The locations of the arguments and of the return value of [signature]
/// given by the A32 FuncDetail, in the format of
/// test/data/a32_aapcs_clang.txt: `arg arg ... ; ret`, a register (`r2`,
/// `s1`, `d3`), a stack offset from SP at the function entry (`[sp+8]`), and
/// two locations joined by `:` for a 64-bit value in two 32-bit parts.
String a32AapcsLocations(String signature, bool hardFloat) {
  final fd = FuncDetail();
  final err =
      fd.init(a32AapcsFuncSignature(signature), a32AapcsEnvironment(hardFloat));
  if (err != AsmJitError.ok) return 'error $err';
  return [
    for (var i = 0; i < fd.argCount; i++) _packText(fd.args[i]),
    ';',
    _packText(fd.rets),
  ].join(' ');
}
