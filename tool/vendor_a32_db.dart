// Copies upstream's AArch32 instruction database (db/isa_aarch32.json of
// asmjit) into assets/db/, which tool/gen_a32_db.dart turns into the A32
// tables of lib/src/asmjit/arm32/a32_inst_db.g.dart.
//
// Upstream has no AArch32 backend: the database (and its parser
// db/aarch32.js, ported by tool/gen_a32_db.dart) is the only AArch32 source
// of upstream. The file is copied verbatim.
//
// Usage: dart run tool/vendor_a32_db.dart [asmjit-master]
import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final root = args.isNotEmpty ? args[0] : 'referencias/asmjit-master';
  final src = File('$root/db/isa_aarch32.json');
  final text = src.readAsStringSync();
  // Sanity check: the file parses and has the A32 encodings.
  final json = jsonDecode(text) as Map<String, dynamic>;
  var a32 = 0;
  for (final group in (json['instructions'] as List).cast<Map>()) {
    for (final inst in (group['data'] as List).cast<Map>()) {
      if (inst.containsKey('a32')) a32++;
    }
  }
  File('assets/db/isa_aarch32.json').writeAsStringSync(text);
  stdout.writeln('assets/db/isa_aarch32.json: $a32 A32 encodings '
      '(from ${src.path})');
}
