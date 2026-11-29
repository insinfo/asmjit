// The deterministic corpus of the Blend2D compression/unicode upstream
// comparisons: a line-by-line mirror of the generators of
// tool/upstream_blend2d_compression/compression_dump.cpp, which recorded the
// upstream results in test/data/blend2d_compression_*.txt and
// test/data/blend2d_unicode.txt (see tool/gen_blend2d_compression_data.dart).

import 'dart:io';
import 'dart:typed_data';

/// A private copy of `BLRandom` (blend2d/core/random_p.h: splitmix64 seeding
/// and xorshift128+), used to generate the test corpus.
final class BLRandom {
  int _d0 = 0;
  int _d1 = 0;

  BLRandom(int seed) {
    reset(seed);
  }

  /// `reset_seed()`.
  void reset(int seed) {
    // The number is arbitrary, it means nothing.
    const kZeroSeed = 0x1F0A2BE71D163FA0;

    // Generate the state data by using splitmix64.
    for (var i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      var x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      if (i == 0) {
        _d0 = x != 0 ? x : kZeroSeed;
      } else {
        _d1 = x != 0 ? x : kZeroSeed;
      }
    }
  }

  /// `next_uint64()` (as a 64-bit two's complement Dart int).
  int nextUint64() {
    var x = _d0;
    var y = _d1;

    x ^= x << 23;
    y ^= y >>> 5;
    x ^= x >>> 18;
    x ^= y;

    _d0 = y;
    _d1 = x;

    return x + y;
  }

  /// `next_uint32()`.
  int nextUint32() => nextUint64() >>> 32;
}

/// FNV-1a 32-bit hash of [n] bytes of [p] at [offset].
int fnv32(Uint8List p, [int offset = 0, int? n]) {
  n ??= p.length - offset;
  var h = 0x811C9DC5;
  for (var i = 0; i < n; i++) {
    h ^= p[offset + i];
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

String hex(Uint8List p, [int offset = 0, int? n]) {
  n ??= p.length - offset;
  final sb = StringBuffer();
  for (var i = 0; i < n; i++) {
    sb.write(p[offset + i].toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

/// `append_random_bytes()` of blend2d/compression/deflate_test.cpp
/// (`TestRandomMode`: 0 = repeats, 1 = nibbles, 2 = two literals, 3 = zeros).
void appendRandomBytes(BytesBuilder out, BLRandom rnd, int n, int randomMode) {
  final dst = Uint8List(n);
  var p = 0;
  var i = n;

  void put(int v, int count) {
    for (var k = 0; k < count; k++) {
      dst[p + k] = (v >>> (k * 8)) & 0xFF;
    }
  }

  switch (randomMode) {
    case 0:
      while (i >= 4) {
        final cat = rnd.nextUint32();
        final pos = p;
        if ((cat & 0x7) == 0x7 && pos > 16) {
          final offset = ((cat >>> 16) % (pos < 32767 ? pos : 32767)) + 1;
          var length = (((cat >>> 8) & 0xFF) + 3) % i;
          if (length < 3) length = 3;
          final end = i - length;
          while (i != end) {
            dst[p] = dst[p - offset];
            p++;
            i--;
          }
          continue;
        } else {
          var val = rnd.nextUint32();
          if ((cat & 0x80000000) != 0) val = (val & 0xFF) * 0x01010101;
          put(val, 4);
          p += 4;
          i -= 4;
        }
      }
      if (i != 0) put(rnd.nextUint32(), i);
    case 1:
      while (i >= 8) {
        put(rnd.nextUint64() & 0x0F0F0F0F0F0F0F0F, 8);
        p += 8;
        i -= 8;
      }
      if (i != 0) put(rnd.nextUint64() & 0x0F0F0F0F0F0F0F0F, i);
    case 2:
      while (i >= 8) {
        put((rnd.nextUint64() & 0x0101010101010101) * 0xFF, 8);
        p += 8;
        i -= 8;
      }
      if (i != 0) put((rnd.nextUint64() & 0x0101010101010101) * 0xFF, i);
    case 3:
      break;
  }
  out.add(dst);
}

const List<String> _kWords = <String>[
  'the', 'quick', 'brown', 'fox', 'jumps', 'over', 'lazy', 'dog', //
  'blend2d', 'deflate', 'compression', 'of', 'a', 'an', 'is', 'pixel', //
  'image', 'path', 'stroke', 'fill', 'context', 'Huffman', 'literal', //
  'match', 'offset', 'length', 'window', 'block', 'zlib', 'png'
];

void _gen(BytesBuilder out, String kind, int n, int seed) {
  switch (kind) {
    case 'rep':
    case 'nib':
    case 'two':
    case 'zero':
      final mode = kind == 'rep'
          ? 0
          : kind == 'nib'
              ? 1
              : kind == 'two'
                  ? 2
                  : 3;
      appendRandomBytes(out, BLRandom(seed), n, mode);
    case 'rnd':
      final rnd = BLRandom(seed);
      final b = Uint8List(n);
      for (var i = 0; i < n; i += 8) {
        final v = rnd.nextUint64();
        for (var k = 0; k < 8 && i + k < n; k++) {
          b[i + k] = (v >>> (k * 8)) & 0xFF;
        }
      }
      out.add(b);
    case 'seq':
      final b = Uint8List(n);
      for (var i = 0; i < n; i++) {
        b[i] = (i * 17) & 0xFF;
      }
      out.add(b);
    case 'text':
      final rnd = BLRandom(seed);
      final b = Uint8List(n);
      var size = 0;
      while (size < n) {
        final v = rnd.nextUint32();
        final w = _kWords[v % _kWords.length];
        for (var k = 0; k < w.length && size < n; k++) {
          b[size++] = w.codeUnitAt(k);
        }
        if (size < n) b[size++] = ((v >>> 16) % 13) == 0 ? 0x0A : 0x20;
      }
      out.add(b);
    case 'mixed':
      const kinds = <String>['rnd', 'text', 'zero', 'rep', 'nib', 'two'];
      var generated = 0;
      var seg = 0;
      while (generated < n) {
        var segN = 12000 + ((seed + seg) % 7) * 1000;
        if (segN > n - generated) segN = n - generated;
        _gen(out, kinds[(seg + seed) % 6], segN, seed * 31 + seg);
        generated += segN;
        seg++;
      }
    case 'litrun':
      // test_deflate_litrunlen() of blend2d/compression/deflate_test.cpp.
      final b = BytesBuilder(copy: false);
      for (var i = 0; i < 2; i++) {
        for (var stride = 1; stride < 251; stride++) {
          final row = Uint8List(251);
          for (var multiple = 0; multiple < 251; multiple++) {
            row[multiple] = (stride * multiple) % 251;
          }
          b.add(row);
        }
      }
      out.add(b.takeBytes());
    default:
      throw ArgumentError('unknown kind $kind');
  }
}

/// `gen()` of compression_dump.cpp.
Uint8List gen(String kind, int n, int seed) {
  final out = BytesBuilder(copy: false);
  _gen(out, kind, n, seed);
  return out.takeBytes();
}

/// `unicode_input()` of compression_dump.cpp.
Uint8List unicodeInput(String kind, int n, int seed) {
  final rnd = BLRandom(seed);
  final out = <int>[];

  void putU8(int cp) {
    if (cp < 0x80) {
      out.add(cp);
    } else if (cp < 0x800) {
      out.add(0xC0 | (cp >>> 6));
      out.add(0x80 | (cp & 63));
    } else if (cp < 0x10000) {
      out.add(0xE0 | (cp >>> 12));
      out.add(0x80 | ((cp >>> 6) & 63));
      out.add(0x80 | (cp & 63));
    } else {
      out.add(0xF0 | (cp >>> 18));
      out.add(0x80 | ((cp >>> 12) & 63));
      out.add(0x80 | ((cp >>> 6) & 63));
      out.add(0x80 | (cp & 63));
    }
  }

  void putU16(int u) {
    out.add(u & 0xFF);
    out.add((u >>> 8) & 0xFF);
  }

  void putU32(int u) {
    for (var k = 0; k < 4; k++) {
      out.add((u >>> (k * 8)) & 0xFF);
    }
  }

  while (out.length < n) {
    final v = rnd.nextUint32();
    final w = v >>> 8;
    if (kind == 'u8' || kind == 'u8v') {
      final t = kind == 'u8' ? v % 16 : v % 13;
      if (t < 6) {
        putU8(w & 0x7F);
      } else if (t < 9) {
        putU8(0x80 + (w % 0x780));
      } else if (t < 11) {
        putU8(0x800 + (w % 0xF800));
      } else if (t < 13) {
        putU8(0x10000 + (w % 0x100000));
      } else if (t == 13) {
        out.add(w & 0xFF);
      } else if (t == 14) {
        out.add(0xC0 | (w & 1));
        out.add(0x80 | ((w >>> 1) & 0x3F));
      } else {
        out.add(
            (w & 1) != 0 ? 0xE0 | ((w >>> 1) & 0xF) : 0xF0 | ((w >>> 1) & 0x7));
      }
    } else if (kind == 'u16' || kind == 'u16v') {
      final t = kind == 'u16' ? v % 8 : v % 5;
      if (t < 4) {
        var cp = w % 0xF800;
        if (cp >= 0xD800) cp += 0x800;
        putU16(cp);
      } else if (t == 4) {
        final cp = w % 0x100000;
        putU16(0xD800 | (cp >>> 10));
        putU16(0xDC00 | (cp & 0x3FF));
      } else if (t == 5) {
        putU16(0xD800 | (w & 0x3FF));
      } else if (t == 6) {
        putU16(0xDC00 | (w & 0x3FF));
      } else {
        putU16(w & 0xFFFF);
      }
    } else if (kind == 'u32' || kind == 'u32v') {
      final t = kind == 'u32' ? v % 8 : v % 5;
      if (t < 4) {
        var cp = w % 0xF800;
        if (cp >= 0xD800) cp += 0x800;
        putU32(cp);
      } else if (t == 4) {
        putU32(0x10000 + (w % 0x100000));
      } else if (t == 5) {
        putU32(0xD800 + (w % 0x800));
      } else if (t == 6) {
        putU32(0x110000 + w);
      } else {
        putU32(rnd.nextUint32());
      }
    } else {
      out.add(w & 0xFF);
    }
  }
  return Uint8List.fromList(out.sublist(0, n));
}

/// Reads the lines of a test data file (skipping `#` comments).
List<String> readDataLines(String name) => File('test/data/$name')
    .readAsLinesSync()
    .where((l) => l.isNotEmpty && !l.startsWith('#'))
    .toList();
