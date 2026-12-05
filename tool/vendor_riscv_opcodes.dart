// Copies the RV64GC part of the official RISC-V opcode database
// (https://github.com/riscv/riscv-opcodes, BSD-3-Clause, see
// assets/db/riscv-opcodes/LICENSE) into assets/db/riscv-opcodes/, which
// tool/gen_rv_db.dart turns into lib/src/asmjit/riscv/rv_inst_db.g.dart.
//
// Upstream asmjit has no RISC-V backend and no RISC-V instruction database
// (only the `Arch::kRISCV32`/`kRISCV64` ids), so the port's RISC-V backend
// takes its encodings from riscv-opcodes instead. Copied verbatim:
//
//   extensions/<file>  instruction encodings of the RV64GC extensions
//                      (I, M, A, F, D, C, Zicsr, Zifencei), including the
//                      `$pseudo_op` aliases
//   arg_lut.csv        bit positions of the encoding fields
//   csrs.csv           CSR names and numbers
//   LICENSE            the riscv-opcodes license
//
// and extracted:
//
//   imm_fields.csv     the `latex_mapping` table of
//                      src/riscv_opcodes/constants.py: which immediate bits
//                      each field holds (`imm[12|10:5]` for `bimm12hi`...),
//                      the only machine-readable description of the
//                      scrambled immediates
//   VERSION            the riscv-opcodes commit
//
// Usage: dart run tool/vendor_riscv_opcodes.dart <riscv-opcodes checkout>
import 'dart:io';

/// The extension files of RV64GC (`G` = IMAFD + Zicsr + Zifencei).
const kExtensionFiles = [
  'rv_i',
  'rv64_i',
  'rv_m',
  'rv64_m',
  'rv_a',
  'rv64_a',
  'rv_f',
  'rv64_f',
  'rv_d',
  'rv64_d',
  'rv_c',
  'rv64_c',
  'rv_c_d',
  'rv_zicsr',
  'rv_zifencei',
];

const kOut = 'assets/db/riscv-opcodes';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/vendor_riscv_opcodes.dart '
        '<riscv-opcodes checkout>');
    exit(64);
  }
  final root = args[0];
  Directory('$kOut/extensions').createSync(recursive: true);

  void copy(String from, String to) =>
      File('$root/$from').copySync('$kOut/$to');

  for (final f in kExtensionFiles) {
    copy('extensions/$f', 'extensions/$f');
  }
  copy('arg_lut.csv', 'arg_lut.csv');
  copy('csrs.csv', 'csrs.csv');
  copy('LICENSE', 'LICENSE');

  // `latex_mapping = { "name": "pattern", ... }` of constants.py.
  final constants =
      File('$root/src/riscv_opcodes/constants.py').readAsStringSync();
  final begin = constants.indexOf('latex_mapping = {');
  final end = constants.indexOf('\n}', begin);
  if (begin < 0 || end < 0) throw StateError('latex_mapping not found');
  final entry = RegExp(r'^\s*"(\w+)":\s*"(.*)",\s*$');
  final fields = StringBuffer()
    ..writeln('# The latex_mapping table of riscv-opcodes '
        'src/riscv_opcodes/constants.py,')
    ..writeln('# copied by tool/vendor_riscv_opcodes.dart; do not edit.');
  var count = 0;
  for (final line in constants.substring(begin, end).split('\n')) {
    final m = entry.firstMatch(line);
    if (m == null) continue;
    fields.writeln('"${m[1]}", "${m[2]}"');
    count++;
  }
  File('$kOut/imm_fields.csv').writeAsStringSync(fields.toString());

  File('$kOut/VERSION').writeAsStringSync(
      'https://github.com/riscv/riscv-opcodes ${_commit(root)}\n');
  stdout.writeln('$kOut: ${kExtensionFiles.length} extension files, '
      '$count immediate field mappings');
}

/// The commit of the checkout at [root] (`.git/HEAD`, resolved through the
/// loose or packed refs).
String _commit(String root) {
  final head = File('$root/.git/HEAD').readAsStringSync().trim();
  if (!head.startsWith('ref: ')) return head;
  final ref = head.substring(5);
  final loose = File('$root/.git/$ref');
  if (loose.existsSync()) return loose.readAsStringSync().trim();
  for (final line in File('$root/.git/packed-refs').readAsLinesSync()) {
    final parts = line.split(' ');
    if (parts.length == 2 &&
        (parts[1] == ref || parts[1].endsWith(ref.split('/').last))) {
      return parts[0];
    }
  }
  return 'unknown';
}
