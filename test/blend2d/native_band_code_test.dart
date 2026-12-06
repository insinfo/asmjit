// The generated code of the native band phase is the recorded one
// (test/data/blend2d_native_band_code.txt, tool/gen_native_band_code.dart)
// for every target on every host: x86-64 SysV/Win64 and AArch64 code is
// generated whatever the host is.
import 'dart:io';

import 'package:test/test.dart';

import 'native_band_code.dart';

void main() {
  final List<String> lines = File('test/data/blend2d_native_band_code.txt')
      .readAsLinesSync()
      .where((String l) => !l.startsWith('#'))
      .toList();
  test('the listing data is present', () => expect(lines, isNotEmpty));
  for (final String line in lines) {
    final List<String> p = line.split(' ');
    test('${p[0]} ${p[1]}', () {
      final code = nativeBandCode(p[0], p[1]);
      expect('${code.length} ${fnv64Hex(code)}', '${p[2]} ${p[3]}',
          reason: 'regenerate with tool/gen_native_band_code.dart if the '
              'change is intended');
    });
  }
}
