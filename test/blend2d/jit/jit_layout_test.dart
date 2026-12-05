// The pipeline data layout (PipeLayout) and the constant table layout
// (JitCommonTable) of the port against `offsetof()` of upstream's structs
// (test/data/blend2d_jit_offsets_<arch>.txt, tool/upstream_blend2d/jit_dump.cpp
// `offsets`, 64-bit builds).
import 'dart:io';

import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:asmjit/src/blend2d/tables/jittables.dart';
import 'package:test/test.dart';

Map<String, int> _read(String arch) {
  final out = <String, int>{};
  for (final line
      in File('test/data/blend2d_jit_offsets_$arch.txt').readAsLinesSync()) {
    final i = line.lastIndexOf(' ');
    if (i < 0) continue;
    out[line.substring(0, i)] = int.parse(line.substring(i + 1));
  }
  return out;
}

void main() {
  for (final arch in const ['a64', 'x64']) {
    group(arch, () {
      final upstream = _read(arch);
      final layout = PipeLayout.p64;
      final table = arch == 'x64' ? JitCommonTable.x86 : JitCommonTable.a64;

      test('pipeline data', () {
        expect(upstream['ptr_size'], 8);
        expect(layout.contextDataSize, upstream['sizeof(ContextData)']);
        expect(layout.maskCommandSize, upstream['sizeof(MaskCommand)']);
        expect(layout.fillDataSize, upstream['sizeof(FillData)']);
        expect(layout.fetchDataSize, upstream['sizeof(FetchData)']);
        var n = 0;
        for (final e in layout.allFields().entries) {
          expect(upstream[e.key], e.value, reason: e.key);
          n++;
        }
        expect(n, greaterThan(100));
      });

      test('constant table', () {
        expect(VecConstTable.x86.size, isNotNull);
        expect(table.size, upstream['sizeof(CommonTable)']);
        var n = 0;
        for (final e in upstream.entries) {
          if (!e.key.startsWith('CommonTable::')) continue;
          final name = e.key.substring('CommonTable::'.length);
          final c = table.entries.firstWhere(
              (c) => c.name == name || c.name == '$name[0]',
              orElse: () => throw StateError('missing $name'));
          expect(table.offsetOf(c), e.value, reason: name);
          n++;
        }
        expect(n, greaterThan(60));
      });
    });
  }
}
