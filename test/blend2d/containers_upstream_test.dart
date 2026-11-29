// Compares BLArray / BLString / BLVar with upstream Blend2D: replays the
// pseudo-random operation sequences of tool/upstream_blend2d/containers_dump.cpp
// and requires every line to match test/data/blend2d_containers.txt.

import 'dart:io';
import 'dart:typed_data';

import 'package:asmjit/src/blend2d/core/api.dart';
import 'package:asmjit/src/blend2d/core/array.dart';
import 'package:asmjit/src/blend2d/core/object.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/core/rgba.dart';
import 'package:asmjit/src/blend2d/core/string.dart';
import 'package:asmjit/src/blend2d/core/var.dart';
import 'package:asmjit/src/blend2d/support/math.dart';
import 'package:test/test.dart';

/// Same generator as the dump.
final class Rnd {
  int state;

  Rnd(this.state);

  int next() {
    state = state * 6364136223846793005 + 1442695040888963407;
    return (state >>> 33) & 0xFFFFFFFF;
  }

  int below(int n) => next() % n;
}

const List<String> kWords = <String>[
  '',
  'a',
  'xy',
  'Blend2D',
  '0123456789abcd',
  '0123456789abcde',
  'The quick brown fox jumps over the lazy dog',
  'hello world!',
];

String hex(int v, int digits) =>
    v.toRadixString(16).toUpperCase().padLeft(digits, '0');

String hex64(int v) => hex(v >>> 32, 8) + hex(v & 0xFFFFFFFF, 8);

String u64Dec(int v) =>
    v >= 0 ? '$v' : BigInt.from(v).toUnsigned(64).toString();

int rcOf(BLObjectCore o) => o.d.sso ? 0 : o.d.impl!.refCount;

/// Item type of an array sequence.
final class ItemType<T> {
  final String name;
  final BLArray<T> Function() create;
  final T Function(Rnd r) gen;
  final String Function(T v) fmt;
  final bool isObject;

  ItemType(this.name, this.create, this.gen, this.fmt, {this.isObject = false});
}

final List<ItemType<Object>> itemTypes = <ItemType<Object>>[];

String stringContent(BLString s) {
  final StringBuffer b = StringBuffer();
  final Uint8List data = s.data;
  for (int i = 0; i < s.size; i++) {
    final int c = data[i];
    if (c >= 32 && c < 127 && c != 0x22 && c != 0x5C) {
      b.writeCharCode(c);
    } else {
      b.write('\\x${hex(c, 2)}');
    }
  }
  return b.toString();
}

void runArray<T>(StringBuffer out, ItemType<T> type, int seed, int steps) {
  out.writeln('=== array ${type.name} $seed');

  final Rnd rnd = Rnd(seed);
  final BLArray<T> a = type.create();
  final BLArray<T> shared = type.create();

  void printArray(int r) {
    out.write(' r=$r size=${a.size} cap=${a.capacity} sso=${a.d.sso ? 1 : 0} '
        'rc=${rcOf(a)} [');
    for (int i = 0; i < a.size; i++) {
      out.write(' ${type.fmt(a[i])}');
    }
    out.writeln(' ]');
  }

  void dispose(Object? v) {
    if (v is BLString) v.reset();
  }

  for (int step = 0; step < steps; step++) {
    if (a.size > 32) {
      final int r = a.clear();
      out.write('$step clear*');
      printArray(r);
      continue;
    }

    final int op = rnd.below(20);
    final int size = a.size;
    int r = BLResultCode.kSuccess;
    out.write('$step op$op');

    switch (op) {
      case 0:
        final T v = type.gen(rnd);
        r = a.append(v);
        dispose(v);
      case 1:
      case 3:
      case 18:
        final int k = 2 + rnd.below(3);
        final List<T> items = <T>[for (int i = 0; i < k; i++) type.gen(rnd)];
        if (op == 1) {
          r = a.modifyV(BLModifyOp.kAppendGrow, items);
        } else if (op == 18) {
          r = a.modifyV(BLModifyOp.kAssignFit, items);
        } else {
          final int idx = rnd.below(size + 1);
          out.write(' idx=$idx');
          r = a.insertV(idx, items);
        }
        out.write(' k=$k');
        items.forEach(dispose);
      case 2:
        final int idx = rnd.below(size + 1);
        final T v = type.gen(rnd);
        out.write(' idx=$idx');
        r = a.insert(idx, v);
        dispose(v);
      case 4:
        final int idx = rnd.below(size + 1);
        out.write(' idx=$idx');
        r = a.remove(idx);
      case 5:
        final int r0 = rnd.below(size + 2);
        final int r1 = rnd.below(size + 2);
        out.write(' range=$r0,$r1');
        r = a.removeRange(BLRange(r0, r1));
      case 6:
        r = a.clear();
      case 7:
        r = a.shrink();
      case 8:
        final int n = rnd.below(40);
        out.write(' n=$n');
        r = a.reserve(n);
      case 9:
        final int n = rnd.below(30);
        final T v = type.gen(rnd);
        out.write(' n=$n');
        if (type.isObject && n < size && ObjectInternal.isInstanceMutable(a)) {
          out.writeln(' skip');
          dispose(v);
          continue;
        }
        r = a.resize(n, v);
        dispose(v);
      case 10:
        final int n = rnd.below(30);
        out.write(' n=$n');
        if (type.isObject && n < size && ObjectInternal.isInstanceMutable(a)) {
          out.writeln(' skip');
          continue;
        }
        r = a.truncate(n);
      case 11:
        shared.assign(a);
      case 12:
        shared.reset();
      case 13:
        final int k = rnd.below(12);
        final BLArray<T> tmp = type.create();
        for (int i = 0; i < k; i++) {
          final T v = type.gen(rnd);
          tmp.append(v);
          dispose(v);
        }
        out.write(' k=$k');
        final bool isMutable = ObjectInternal.isInstanceMutable(a);
        if (k > size && (!isMutable || k > a.capacity || type.isObject)) {
          out.writeln(' skip');
          tmp.reset();
          continue;
        }
        r = a.assignData(tmp.view());
        tmp.reset();
      case 14:
        r = a.appendData(a.view());
      case 15:
        final int idx = rnd.below(size + 1);
        out.write(' idx=$idx');
        r = a.insertData(idx, a.view());
      case 16:
        final T v = type.gen(rnd);
        if (size == 0) {
          out.writeln(' empty');
          dispose(v);
          continue;
        }
        final int idx = rnd.below(size);
        out.write(' idx=$idx');
        r = a.replace(idx, v);
        dispose(v);
      case 17:
        final int r0 = rnd.below(size + 2);
        final int r1 = rnd.below(size + 2);
        final int k = rnd.below(5);
        final BLArray<T> tmp = type.create();
        for (int i = 0; i < k; i++) {
          final T v = type.gen(rnd);
          tmp.append(v);
          dispose(v);
        }
        out.write(' range=$r0,$r1 k=$k');
        final int end = r1 < size ? r1 : size;
        final int index = r0 < end ? r0 : end;
        final int rangeSize = end - index;
        if (rangeSize != 0 &&
            rangeSize != k &&
            ObjectInternal.isInstanceMutable(a)) {
          out.writeln(' skip');
          tmp.reset();
          continue;
        }
        r = a.replaceData(BLRange(r0, r1), tmp.view());
        tmp.reset();
      case 19:
        r = a.makeMutable(BLArrayDataOut());
    }

    printArray(r);
  }
  a.reset();
  shared.reset();
}

void printString(StringBuffer out, BLString s, int r) {
  out.writeln(' r=$r size=${s.size} cap=${s.capacity} sso=${s.d.sso ? 1 : 0} '
      'rc=${rcOf(s)} "${stringContent(s)}"');
}

int _c(String s) => s.codeUnitAt(0);

void runString(StringBuffer out, int seed, int steps) {
  out.writeln('=== string $seed');

  final Rnd rnd = Rnd(seed);
  final BLString s = BLString();
  final BLString t = BLString();

  for (int step = 0; step < steps; step++) {
    if (s.size > 200) {
      final int r = s.clear();
      out.write('$step clear*');
      printString(out, s, r);
      continue;
    }

    final int op = rnd.below(20);
    final int size = s.size;
    int r = BLResultCode.kSuccess;
    out.write('$step op$op');

    switch (op) {
      case 0:
        final int c = _c('a') + rnd.below(26);
        final int n = 1 + rnd.below(3);
        out.write(' n=$n');
        r = s.appendChar(c, n);
      case 1:
        r = s.append(kWords[rnd.below(kWords.length)]);
      case 2:
        final String w = kWords[rnd.below(kWords.length)];
        if (!StringInternal.isInstanceMutable(s) &&
            w.length <= BLString.kSSOCapacity) {
          out.writeln(' skip');
          continue;
        }
        r = s.assign(w);
      case 3:
        final int c = _c('A') + rnd.below(26);
        final int n = rnd.below(21);
        out.write(' n=$n');
        r = s.assignChar(c, n);
      case 4:
        final int idx = rnd.below(size + 1);
        final String w = kWords[rnd.below(kWords.length)];
        out.write(' idx=$idx');
        r = s.insert(idx, w);
      case 5:
        final int idx = rnd.below(size + 1);
        out.write(' idx=$idx');
        r = s.insert(idx, s);
      case 6:
        final int idx = rnd.below(size + 1);
        final int c = _c('0') + rnd.below(10);
        final int n = rnd.below(5);
        out.write(' idx=$idx n=$n');
        r = s.insertChar(idx, c, n);
      case 7:
        final int r0 = rnd.below(size + 2);
        final int r1 = rnd.below(size + 2);
        out.write(' range=$r0,$r1');
        r = s.removeRange(BLRange(r0, r1));
      case 8:
        r = s.clear();
      case 9:
        r = s.shrink();
      case 10:
        final int n = rnd.below(64);
        out.write(' n=$n');
        r = s.reserve(n);
      case 11:
        final int n = rnd.below(40);
        final int c = _c('a') + rnd.below(26);
        out.write(' n=$n');
        r = s.resize(n, c);
      case 12:
        final int n = rnd.below(40);
        out.write(' n=$n');
        r = s.truncate(n);
      case 13:
        t.assign(s);
      case 14:
        t.reset();
      case 15:
        r = s.prepend(kWords[rnd.below(kWords.length)]);
      case 16:
        final int v = (rnd.next() % 200001) - 100000;
        final String w = kWords[rnd.below(kWords.length)];
        final int len = blStringFormat('%d:%s', <Object?>[v, w])!.length;
        if (!StringInternal.isInstanceMutable(s) &&
            len <= BLString.kSSOCapacity) {
          out.writeln(' skip');
          continue;
        }
        r = s.assignFormat('%d:%s', <Object?>[v, w]);
      case 17:
        final int v = rnd.next();
        final String w = kWords[rnd.below(kWords.length)];
        final int f = rnd.below(3);
        out.write(' f=$f');
        if (f == 0) {
          r = s.appendFormat('[%-9s|%04x]', <Object?>[w, v & 0xFFFF]);
        } else if (f == 1) {
          r = s.appendFormat('%u%c', <Object?>[v, _c('a') + v % 26]);
        } else {
          r = s.appendFormat('%8.3s<%+d>', <Object?>[w, (v % 1000) - 500]);
        }
      case 18:
        final int idx = rnd.below(size + 1);
        out.write(' idx=$idx');
        r = s.insert(idx, s.view());
      case 19:
        r = s.append(s);
    }

    printString(out, s, r);
  }
  s.reset();
  t.reset();
}

void runGrowth(StringBuffer out) {
  out.writeln('=== growth array uint8');
  {
    final BLArray<int> a = BLArray.uint8();
    int cap = a.capacity;
    out.write('$cap');
    for (int i = 0; i < 300000; i++) {
      a.append(i & 0xFF);
      if (a.capacity != cap) {
        cap = a.capacity;
        out.write(' $cap');
      }
    }
    out.writeln();
  }
  out.writeln('=== growth array double');
  {
    final BLArray<double> a = BLArray.float64();
    int cap = a.capacity;
    out.write('$cap');
    for (int i = 0; i < 100000; i++) {
      a.append(i.toDouble());
      if (a.capacity != cap) {
        cap = a.capacity;
        out.write(' $cap');
      }
    }
    out.writeln();
  }
  out.writeln('=== growth array string');
  {
    final BLArray<BLString> a = BLArray.objects(BLString.view);
    final BLString s = BLString.fromString('x');
    int cap = a.capacity;
    out.write('$cap');
    for (int i = 0; i < 5000; i++) {
      a.append(s);
      if (a.capacity != cap) {
        cap = a.capacity;
        out.write(' $cap');
      }
    }
    out.writeln(' rc=${rcOf(s)}');
  }
  out.writeln('=== growth array appendv uint32');
  {
    final BLArray<int> a = BLArray.uint32();
    int cap = a.capacity;
    out.write('$cap');
    for (int i = 0; i < 20000; i++) {
      a.appendV(<int>[i, i + 1, i + 2]);
      if (a.capacity != cap) {
        cap = a.capacity;
        out.write(' $cap');
      }
    }
    out.writeln();
  }
  out.writeln('=== growth string');
  {
    final BLString s = BLString();
    int cap = s.capacity;
    out.write('$cap');
    for (int i = 0; i < 2000000; i++) {
      s.appendChar(_c('a') + (i % 25));
      if (s.capacity != cap) {
        cap = s.capacity;
        out.write(' $cap');
      }
    }
    out.writeln();
  }
  out.writeln('=== growth string fit');
  {
    final BLString s = BLString();
    int cap = s.capacity;
    out.write('$cap');
    final Uint8List buf = Uint8List.fromList(<int>[_c('q'), 0]);
    for (int i = 0; i < 300; i++) {
      blStringApplyOpData(s, BLModifyOp.kAppendFit, buf, 0, 1);
      if (s.capacity != cap) {
        cap = s.capacity;
        out.write(' $cap');
      }
    }
    out.writeln();
  }
}

void printVarValue(StringBuffer out, String desc, BLVar v) {
  out.write('$desc type=${v.type}');

  final BLOut<bool> b = BLOut<bool>(false);
  int r = v.toBool(b);
  out.write(' bool=$r:${b.value ? 1 : 0}');

  final BLOut<int> i32 = BLOut<int>(0);
  r = v.toInt32(i32);
  out.write(' i32=$r:${i32.value}');

  final BLOut<int> i64 = BLOut<int>(0);
  r = v.toInt64(i64);
  out.write(' i64=$r:${i64.value}');

  final BLOut<int> u32 = BLOut<int>(0);
  r = v.toUInt32(u32);
  out.write(' u32=$r:${u32.value}');

  final BLOut<int> u64 = BLOut<int>(0);
  r = v.toUInt64(u64);
  out.write(' u64=$r:${u64Dec(u64.value)}');

  final BLOut<double> f64 = BLOut<double>(0.0);
  r = v.toDouble(f64);
  out.write(' f64=$r:${hex64(Math.f64ToBits(f64.value))}');

  final BLRgba rgba = BLRgba(0.0, 0.0, 0.0, 0.0);
  r = v.toRgba(rgba);
  out.write(' rgba=$r:${hex(Math.f32ToBits(rgba.r), 8)},'
      '${hex(Math.f32ToBits(rgba.g), 8)},${hex(Math.f32ToBits(rgba.b), 8)},'
      '${hex(Math.f32ToBits(rgba.a), 8)}');

  final BLRgba32 rgba32 = BLRgba32(0);
  r = v.toRgba32(rgba32);
  out.write(' rgba32=$r:${hex(rgba32.value, 8)}');

  final BLRgba64 rgba64 = BLRgba64(0);
  r = v.toRgba64(rgba64);
  out.writeln(' rgba64=$r:${hex64(rgba64.value)}');
}

void runVar(StringBuffer out) {
  out.writeln('=== var');

  final List<BLVar> values = <BLVar>[
    BLVar(),
    BLVar.fromBool(false),
    BLVar.fromBool(true),
    BLVar.fromInt64(0),
    BLVar.fromInt64(1),
    BLVar.fromInt64(-1),
    BLVar.fromInt64(2147483647),
    BLVar.fromInt64(2147483648),
    BLVar.fromInt64(-2147483648),
    BLVar.fromInt64(-2147483649),
    BLVar.fromInt64(4294967295),
    BLVar.fromInt64(4294967296),
    BLVar.fromInt64(-9223372036854775807 - 1),
    BLVar.fromInt64(1 << 53),
    BLVar.fromInt64((1 << 53) + 1),
    BLVar.fromUInt64(0),
    BLVar.fromUInt64(1),
    BLVar.fromUInt64(4294967295),
    BLVar.fromUInt64(4294967296),
    BLVar.fromUInt64(1 << 62),
    BLVar.fromUInt64((1 << 62) + 1),
    BLVar.fromDouble(0.0),
    BLVar.fromDouble(-0.0),
    BLVar.fromDouble(1.0),
    BLVar.fromDouble(-1.0),
    BLVar.fromDouble(0.5),
    BLVar.fromDouble(-2.5),
    BLVar.fromDouble(123456.75),
    BLVar.fromDouble(2147483647.0),
    BLVar.fromDouble(2147483648.0),
    BLVar.fromDouble(-2147483648.0),
    BLVar.fromDouble(-2147483649.0),
    BLVar.fromDouble(4294967295.0),
    BLVar.fromDouble(4294967296.0),
    BLVar.fromDouble(4611686018427387904.0),
    BLVar.fromDouble(-9223372036854775808.0),
    BLVar.fromDouble(1e20),
    BLVar.fromDouble(-1e20),
    BLVar.fromDouble(double.nan),
    BLVar.fromDouble(double.infinity),
    BLVar.fromDouble(double.negativeInfinity),
    BLVar.fromRgba32(BLRgba32(0xFF102030)),
    BLVar.fromRgba32(BLRgba32(0x00000000)),
    BLVar.fromRgba64(BLRgba64(0xFFFF102030405060)),
    BLVar.fromRgba64(BLRgba64(0x8000800080008000)),
    BLVar.fromRgba(BLRgba(0.25, 0.5, 0.75, 1.0)),
    BLVar.fromRgba(BLRgba(0.0, 0.0, 0.0, 0.0)),
    BLVar.fromRgba(BLRgba(1.5, -0.25, 0.1, 0.7)),
    BLVar.move(BLString.fromString('')),
    BLVar.move(BLString.fromString('x')),
    BLVar.move(BLString.fromString('x')),
    BLVar.move(BLString.fromString('a string longer than the SSO capacity')),
  ];

  for (int i = 0; i < values.length; i++) {
    printVarValue(out, 'v$i', values[i]);
  }

  for (int i = 0; i < values.length; i++) {
    out.write('eq$i');
    for (int j = 0; j < values.length; j++) {
      out.write(' ${values[i].equals(values[j]) ? 1 : 0}'
          '${values[i].strictEquals(values[j]) ? 1 : 0}');
    }
    out.writeln();
  }

  const List<int> ints = <int>[
    0, 1, -1, 2, 2147483648, -9223372036854775807 - 1, (1 << 53) + 1, //
  ];
  final List<int> uints = <int>[0, 1, 2, 4294967296, 1 << 63, (1 << 53) + 1];
  final List<double> dbls = <double>[
    0.0, -0.0, 1.0, 0.5, 2.0, 2147483648.0, double.nan, //
  ];
  for (int i = 0; i < values.length; i++) {
    final BLVar v = values[i];
    out.write('eqt$i');
    out.write(' b${blVarEqualsBool(v, false) ? 1 : 0}'
        '${blVarEqualsBool(v, true) ? 1 : 0}');
    for (final int x in ints) {
      out.write(' i${blVarEqualsInt64(v, x) ? 1 : 0}');
    }
    for (final int x in uints) {
      out.write(' u${blVarEqualsUInt64(v, x) ? 1 : 0}');
    }
    for (final double x in dbls) {
      out.write(' d${blVarEqualsDouble(v, x) ? 1 : 0}');
    }
    out.write(' n${blVarEqualsNull(v) ? 1 : 0}');
    out.write(' c${blVarEqualsRgba32(v, 0xFF102030) ? 1 : 0}'
        '${blVarEqualsRgba64(v, 0xFFFF102030405060) ? 1 : 0}');
    out.writeln(
        ' f${blVarEqualsRgba(v, BLRgba(0.25, 0.5, 0.75, 1.0)) ? 1 : 0}');
  }
}

String _f32Hex(double v) => hex(Math.f32ToBits(v), 8);

void main() {
  final List<String> expected =
      File('test/data/blend2d_containers.txt').readAsLinesSync();

  final ItemType<int> int32 = ItemType<int>('int32', BLArray.int32,
      (Rnd r) => r.next() - 0x40000000, (int v) => '$v');
  final ItemType<int> uint8 = ItemType<int>(
      'uint8', BLArray.uint8, (Rnd r) => r.next() & 0xFF, (int v) => '$v');
  final ItemType<int> uint64 = ItemType<int>(
      'uint64', BLArray.uint64, (Rnd r) => (r.next() << 33) ^ r.next(), hex64);
  final ItemType<double> float32 = ItemType<double>('float32', BLArray.float32,
      (Rnd r) => Math.f32(((r.next() % 20001) - 10000) * 0.125), _f32Hex);
  final ItemType<double> float64 = ItemType<double>(
      'float64',
      BLArray.float64,
      (Rnd r) => ((r.next() % 2000001) - 1000000) / 64.0,
      (double v) => hex64(Math.f64ToBits(v)));
  final ItemType<Uint8List> struct3 =
      ItemType<Uint8List>('struct3', () => BLArray.struct(3), (Rnd r) {
    final int x = r.next();
    return Uint8List.fromList(
        <int>[x & 0xFF, (x >> 8) & 0xFF, (x >> 16) & 0xFF]);
  }, (Uint8List v) => '${hex(v[0], 2)}${hex(v[1], 2)}${hex(v[2], 2)}');
  final ItemType<BLString> string = ItemType<BLString>(
      'string',
      () => BLArray.objects(BLString.view),
      (Rnd r) => BLString.fromString(kWords[r.below(kWords.length)]),
      (BLString v) => '"${v.toString()}"',
      isObject: true);

  test('upstream container sequences', () {
    final StringBuffer out = StringBuffer();
    for (final int seed in <int>[1, 2]) {
      runArray(out, int32, seed, 200);
      runArray(out, uint8, seed, 200);
      runArray(out, uint64, seed, 200);
      runArray(out, float32, seed, 200);
      runArray(out, float64, seed, 200);
      runArray(out, struct3, seed, 200);
      runArray(out, string, seed, 250);
      runString(out, seed, 400);
    }
    runGrowth(out);
    runVar(out);

    final List<String> actual = out.toString().split('\n');
    if (actual.isNotEmpty && actual.last.isEmpty) actual.removeLast();

    String section = '';
    for (int i = 0; i < expected.length && i < actual.length; i++) {
      if (expected[i].startsWith('===')) section = expected[i];
      if (expected[i] != actual[i]) {
        fail('line ${i + 1} differs ($section)\n'
            'upstream: ${expected[i]}\n'
            'port:     ${actual[i]}');
      }
    }
    expect(actual.length, expected.length);
  });
}
