/// Aggregates all codegen tools (ported from `tools/tablegen*.js`).
///
/// Generates x86, AArch64, AArch32 and RISC-V instruction databases and
/// dispatch tables using only local assets (no dependency on `referencias/`).
///
/// Usage:
///   dart run tool/gen_tables.dart
///   dart run tool/gen_tables.dart assets/db/custom_dir
///
/// Opcional: passar um header para enumgen como terceiro argumento
/// (ex.: dart run tool/gen_tables.dart assets/db include/myenum.h)

import 'dart:async';

import 'gen_a32_db.dart' as a32;
import 'gen_a64_db.dart' as a64;
import 'gen_a64_emitter.dart' as a64emitter;
import 'gen_a64_encoder.dart' as a64enc;
import 'gen_rv_db.dart' as rvdb;
import 'gen_x86_db.dart' as x86;
import 'gen_x86_emitter.dart' as x86emitter;
import 'gen_x86_instapi.dart' as x86api;
import 'gen_x86_rwinfo.dart' as x86rw;
import 'gen_enum.dart' as enumgen;

Future<void> main(List<String> args) async {
  final dbDir = args.isNotEmpty ? args[0] : 'assets/db';
  final x86Json = '$dbDir/isa_x86.json';
  final a64Json = '$dbDir/isa_aarch64.json';
  final enumHeader = args.length > 1 ? args[1] : null;

  print('=== Running all table generators (Dart port) ===');
  await x86.generateX86Db(jsonPath: x86Json);
  // Reads the x86 instruction ids of the database generated above as of
  // the last build; rerun if the instruction set changed.
  x86rw.main();
  x86api.main();
  // The typed instruction API (x86emitter.h), checked against the ids above.
  x86emitter.generateX86Emitter(input: '$dbDir/x86_emitter.txt');
  await a64.generateA64Db(jsonPath: a64Json);
  a64enc.generateA64Encoder(
      instdbPath: '$dbDir/a64_instdb.txt',
      dataPath: '$dbDir/a64_encoding_data.txt');
  // The typed instruction API (a64emitter.h), mapped to the ids above.
  a64emitter.generateA64Emitter(
      input: '$dbDir/a64_emitter.txt', upInstDb: '$dbDir/a64_instdb.txt');
  // RISC-V (no upstream counterpart): riscv-opcodes, vendored in
  // assets/db/riscv-opcodes/.
  rvdb.generateRVDb();
  // AArch32 (A32): no upstream backend, the tables come from the database.
  a32.generateA32Db(jsonPath: '$dbDir/isa_aarch32.json');
  if (enumHeader != null) {
    final out = 'tool/generated_enum.g.dart';
    print('Enumgen: $enumHeader -> $out');
    // gen_enum main is sync; wrap in Future to keep signature async.
    await Future<void>.sync(() => enumgen.main([enumHeader, out]));
  }
  print('=== Done (tablegen Dart port) ===');
}
