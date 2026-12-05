// Port of blend2d-testing/generator/bl_generator.h (namespace StupidHash):
// a brute force finder of hash functions that map uint32_t keys (OpenType
// tags) to consecutive IDs, and the C++ code generator of the found
// functions (used by tool/bl_generator.dart, the port of bl_generator.cpp).
//
// Threads: upstream's `run_async()` runs 30 threads that take ranges of
// multipliers from a mutex-protected counter. The port runs the workers in
// isolates; the main isolate owns the counter and the shared results (the
// mutex): workers request ranges and report what they find with messages,
// and the main isolate applies the reports in arrival order, like the
// critical sections upstream. A worker reports a range's finds when it asks
// for the next range (upstream takes the lock at every find); the results
// are the same kind (which of the equally good multipliers wins depends on
// the scheduling, upstream too). With `threadCount: 1` the search is
// deterministic: ranges are searched in order and the first best
// multiplier wins.
//
// All arithmetic is uint32_t (masked), like upstream.
//
// Upstream bug (kept, the port's code isn't generated with this tool): the
// second hash function is searched with `mulOp2()`, which adds
// `13 << shift` to the product, but the tables are built and the C++ code
// is printed with the plain product, so the printed function can map some
// tags to the wrong ID. In the run recorded in
// test/data/blend2d_generator.txt `script_tag_to_id()` loses 11 of 173 tags
// (test/blend2d/bl_generator_test.dart).
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

// Utility Functions
// =================

int alignUpToPowerOf2(int n) {
  n = (n - 1) & 0xFFFFFFFF;

  n |= n >>> 1;
  n |= n >>> 2;
  n |= n >>> 4;
  n |= n >>> 8;
  n |= n >>> 16;

  return (n + 1) & 0xFFFFFFFF;
}

int countTrailingBits(int n) {
  for (int i = 0; i < 32; i++) {
    if ((n & (1 << i)) != 0) return i;
  }
  return 32;
}

/// `replace_in_string()`: replaces every [pattern] in [str] (returned with
/// the count).
(String, int) replaceInString(String str, String pattern, String replacement) {
  int pos = 0;
  int count = 0;

  for (;;) {
    pos = str.indexOf(pattern, pos);
    if (pos < 0) return (str, count);
    str = str.replaceRange(pos, pos + pattern.length, replacement);
    pos += replacement.length;
    count++;
  }
}

int mul64Op1(int value, int adder, int multiplier, int shift) {
  // `(value + adder) * multiplier` is a 64-bit product; Dart ints wrap the
  // same way (two's complement), `>>>` shifts it as unsigned.
  final int v = (value + adder) & 0xFFFFFFFF;
  return ((v * multiplier) >>> shift) & 0xFFFFFFFF;
}

int mulOp1(int value, int multiplier, int shift) =>
    ((value * multiplier) & 0xFFFFFFFF) >>> shift;

int mulOp2(int value, int multiplier, int shift) =>
    ((value * multiplier + ((13 << shift) & 0xFFFFFFFF)) & 0xFFFFFFFF) >>>
    shift;

// [Pseudo] Random Number Generator
// ================================

/// `StupidHash::Random` (xorshift128+, steps 23/18/5; seeded by splitmix64).
final class Random {
  static const int kStep1Shl = 23;
  static const int kStep2Shr = 18;
  static const int kStep3Shr = 5;

  final Int64List _state = Int64List(2);

  Random([int seed = 0]) {
    reset(seed);
  }

  void reset([int seed = 0]) {
    // The number is arbitrary, it means nothing.
    const int kZeroSeed = 0x1F0A2BE71D163FA0;

    // Generate the state data by using splitmix64.
    for (int i = 0; i < 2; i++) {
      seed += 0x9E3779B97F4A7C15;
      int x = seed;
      x = (x ^ (x >>> 30)) * 0xBF58476D1CE4E5B9;
      x = (x ^ (x >>> 27)) * 0x94D049BB133111EB;
      x = x ^ (x >>> 31);
      _state[i] = x != 0 ? x : kZeroSeed;
    }
  }

  int nextUInt32() => nextUInt64() >>> 32;

  int nextUInt64() {
    int x = _state[0];
    int y = _state[1];

    x ^= x << kStep1Shl;
    y ^= y >>> kStep3Shr;
    x ^= x >>> kStep2Shr;
    x ^= y;

    _state[0] = y;
    _state[1] = x;
    return x + y;
  }
}

// Bit Array
// =========

/// `StupidHash::BitArray` (32-bit words; upstream uses `size_t` words,
/// which only changes the storage).
final class BitArray {
  Uint32List _bits = Uint32List(0);

  void resize(int size) {
    _bits = Uint32List((size + 31) >>> 5);
    clear();
  }

  void clear() => _bits.fillRange(0, _bits.length, 0);

  bool hasBit(int bitIndex) =>
      (_bits[bitIndex >>> 5] & (1 << (bitIndex & 31))) != 0;

  void setBit(int bitIndex) {
    _bits[bitIndex >>> 5] |= 1 << (bitIndex & 31);
  }

  Uint32List get words => _bits;
  set words(Uint32List value) => _bits = value;
}

// Hash Function
// =============

/// `HashFunction::Param`.
final class Param {
  bool used = false;
  int multiplier = 0;
  int shift = 0;
  List<int> table = [];
}

/// `HashFunction`.
final class HashFunction {
  final List<Param> params = [Param(), Param()];
  List<(int, int)> remaining = [];

  String body(String prototype, String inputValue, String checkIdBefore,
      String checkIdAfter) {
    // Single hash table.
    const String functionTemplate1 = '{\n'
        r'  static const $TABLE_TYPE_A$ hash_table[$TABLE_SIZE_A$] = {'
        '\n'
        r'$TABLE_VALUES_A$'
        '\n'
        '  };\n'
        '\n'
        r'  uint32_t h1 = ($INPUT_VALUE$ * $HASH_MULTIPLIER_A$u) >> $HASH_SHIFT_A$u;'
        '\n'
        '  uint32_t i1 = hash_table[h1];\n'
        '  uint32_t index = 0xFFFFFFFFu;\n'
        '\n'
        r'  if ($CHECK_ID_BEFORE$i1$CHECK_ID_AFTER$ == $INPUT_VALUE$)'
        '\n'
        '    index = i1;\n'
        r'$REMAINING_CHECKS$'
        '\n'
        '  return index;\n'
        '}\n';

    // Single hash table, two hash functions.
    const String functionTemplate2 = '{\n'
        r'  static const $TABLE_TYPE_A$ hash_table[$TABLE_SIZE_A$] = {'
        '\n'
        r'$TABLE_VALUES_A$'
        '\n'
        '  };\n'
        '\n'
        r'  uint32_t h1 = ($INPUT_VALUE$ * $HASH_MULTIPLIER_A$u) >> $HASH_SHIFT_A$u;'
        '\n'
        r'  uint32_t h2 = ($INPUT_VALUE$ * $HASH_MULTIPLIER_B$u) >> $HASH_SHIFT_B$u;'
        '\n'
        '\n'
        '  uint32_t i1 = hash_table[h1];\n'
        '  uint32_t i2 = hash_table[h2];\n'
        '\n'
        '  uint32_t index = 0xFFFFFFFFu;\n'
        '\n'
        r'  if ($CHECK_ID_BEFORE$i1$CHECK_ID_AFTER$ == $INPUT_VALUE$)'
        '\n'
        '    index = i1;\n'
        '\n'
        r'  if ($CHECK_ID_BEFORE$i2$CHECK_ID_AFTER$ == $INPUT_VALUE$)'
        '\n'
        '    index = i2;\n'
        r'$REMAINING_CHECKS$'
        '\n'
        '  return index;\n'
        '}\n';

    // Two hash tables, two hash functions.
    const String functionTemplate3 = '{\n'
        r'  static const $TABLE_TYPE_A$ hashTable1[$TABLE_SIZE_A$] = {'
        '\n'
        r'$TABLE_VALUES_A$'
        '\n'
        '  };\n'
        '\n'
        r'  static const $TABLE_TYPE_B$ hashTable2[$TABLE_SIZE_B$] = {'
        '\n'
        r'$TABLE_VALUES_B$'
        '\n'
        '  };\n'
        '\n'
        r'  uint32_t h1 = ($INPUT_VALUE$ * $HASH_MULTIPLIER_A$u) >> $HASH_SHIFT_A$u;'
        '\n'
        r'  uint32_t h2 = ($INPUT_VALUE$ * $HASH_MULTIPLIER_B$u) >> $HASH_SHIFT_B$u;'
        '\n'
        '\n'
        '  uint32_t i1 = hashTable1[h1];\n'
        '  uint32_t i2 = hashTable2[h2];\n'
        '\n'
        '  uint32_t index = 0xFFFFFFFFu;\n'
        '\n'
        r'  if ($CHECK_ID_BEFORE$i1$CHECK_ID_AFTER$ == $INPUT_VALUE$)'
        '\n'
        '    index = i1;\n'
        '\n'
        r'  if ($CHECK_ID_BEFORE$i2$CHECK_ID_AFTER$ == $INPUT_VALUE$)'
        '\n'
        '    index = i2;\n'
        r'$REMAINING_CHECKS$'
        '\n'
        '  return index;\n'
        '}\n';

    String formatTable(List<int> t) {
      final StringBuffer s = StringBuffer('    ');
      for (int i = 0; i < t.length; i++) {
        if (i != 0) {
          if ((i % 24) == 0) {
            s.write(',\n    ');
          } else {
            s.write(', ');
          }
        }
        s.write(t[i] != 0xFFFFFFFF ? t[i] : 0);
      }
      return s.toString();
    }

    String valueTypeOfTable(List<int> t) {
      int greatest = 0;
      for (int i = 0; i < t.length; i++) {
        if (t[i] == 0xFFFFFFFF) continue;
        if (greatest < t[i]) greatest = t[i];
      }

      if (greatest > 65535) {
        return 'uint32_t';
      } else if (greatest > 255) {
        return 'uint16_t';
      } else {
        return 'uint8_t';
      }
    }

    // `1u << 32` (an unused function's shift is 0) is undefined behavior
    // upstream; x86 and AArch64 shift by `32 & 31`. The masks aren't used
    // by the templates.
    final int bitMask0 =
        ((1 << ((32 - params[0].shift) & 31)) - 1) & 0xFFFFFFFF;
    final int bitMask1 =
        ((1 << ((32 - params[1].shift) & 31)) - 1) & 0xFFFFFFFF;

    String body;
    if (params[1].used) {
      body = params[1].table.isEmpty ? functionTemplate2 : functionTemplate3;
    } else {
      body = functionTemplate1;
    }

    String remainingChecks = '';
    if (remaining.isNotEmpty) {
      for (final (int key, int keyValue) in remaining) {
        String condition = '\n'
            r'  if ($INPUT_VALUE$ == $KEY$)'
            '\n'
            r'    index = $KEY_VALUE$;'
            '\n';
        condition = replaceInString(condition, r'$INPUT_VALUE$', inputValue).$1;
        condition = replaceInString(condition, r'$KEY$', '$key').$1;
        condition = replaceInString(condition, r'$KEY_VALUE$', '$keyValue').$1;
        remainingChecks += condition;
      }
    }

    String r(String s, String pattern, String replacement) =>
        replaceInString(s, pattern, replacement).$1;

    body = r(body, r'$INPUT_VALUE$', inputValue);
    body = r(body, r'$CHECK_ID_BEFORE$', checkIdBefore);
    body = r(body, r'$CHECK_ID_AFTER$', checkIdAfter);

    body = r(body, r'$HASH_MULTIPLIER_A$', '${params[0].multiplier}');
    body = r(body, r'$HASH_MULTIPLIER_B$', '${params[1].multiplier}');
    body = r(body, r'$HASH_SHIFT_A$', '${params[0].shift}');
    body = r(body, r'$HASH_SHIFT_B$', '${params[1].shift}');
    body = r(body, r'$HASH_MASK_A$', '$bitMask0');
    body = r(body, r'$HASH_MASK_B$', '$bitMask1');
    body = r(body, r'$TABLE_TYPE_A$', valueTypeOfTable(params[0].table));
    body = r(body, r'$TABLE_TYPE_B$', valueTypeOfTable(params[1].table));
    body = r(body, r'$TABLE_SIZE_A$', '${params[0].table.length}');
    body = r(body, r'$TABLE_SIZE_B$', '${params[1].table.length}');
    body = r(body, r'$TABLE_VALUES_A$', formatTable(params[0].table));
    body = r(body, r'$TABLE_VALUES_B$', formatTable(params[1].table));
    body = r(body, r'$REMAINING_CHECKS$', remainingChecks);
    body = '$prototype $body';

    return body;
  }
}

// Workers (run_async)
// ===================

/// The searches `find_hash_function()` runs in parallel.
enum _Search { first, secondSameTable, second }

final class _WorkerSetup {
  final _Search search;
  final SendPort port;
  final Uint32List values;
  final int bucketCount;
  final int shift;
  final int mStep;

  /// `occupied1` of the second search with the same bucket list.
  final Uint32List? occupied;

  _WorkerSetup(this.search, this.port, this.values, this.bucketCount,
      this.shift, this.mStep, this.occupied);
}

/// One worker (upstream's thread lambda). Requests ranges with
/// `['next', reports]`, gets `[base, globalBest]` (base 0xFFFFFFFF = stop).
Future<void> _workerMain(_WorkerSetup s) async {
  final ReceivePort inbox = ReceivePort();
  final StreamIterator<Object?> replies = StreamIterator(inbox);
  final Uint32List values = s.values;
  final int size = values.length;
  final int shift = s.shift;

  final BitArray occupied1 = BitArray()..resize(s.bucketCount);
  final BitArray occupied2 = BitArray()..resize(s.bucketCount);
  final BitArray occupied = BitArray()..resize(s.bucketCount);
  final BitArray? fixed =
      s.occupied == null ? null : (BitArray()..words = s.occupied!);

  int localBestCollisions1 = 0xFFFFFFFF;
  int localBestCollisions2 = 0xFFFFFFFF;
  List<Object> reports = [];

  s.port.send(['hello', inbox.sendPort]);

  for (;;) {
    s.port.send(['next', reports]);
    reports = [];
    if (!await replies.moveNext()) break;
    final List<Object?> reply = replies.current! as List<Object?>;
    final int base = reply[0]! as int;
    int globalBest = reply[1]! as int;
    if (base == 0xFFFFFFFF) break;

    switch (s.search) {
      case _Search.first:
        for (int index = 0; index < s.mStep; index++) {
          final int m1 = (base + index) & 0xFFFFFFFF;
          int collisions = 0;
          int moreThan2Collisions = 0;

          occupied1.clear();
          occupied2.clear();

          for (int i = 0; i < size; i++) {
            final int h = mulOp1(values[i], m1, shift);
            if (occupied1.hasBit(h)) {
              collisions++;
              if (occupied2.hasBit(h)) moreThan2Collisions++;
              occupied2.setBit(h);
            }
            occupied1.setBit(h);
          }

          if (collisions < localBestCollisions2 && moreThan2Collisions == 0) {
            localBestCollisions2 = collisions;
            reports.add(['third', m1, collisions]);
          }

          if (collisions < localBestCollisions1) {
            // Upstream assigns the global best before updating it.
            localBestCollisions1 = globalBest;
            if (collisions < globalBest) globalBest = collisions;
            reports.add(['found', m1, collisions]);
          }
        }

      case _Search.secondSameTable:
      case _Search.second:
        for (int index = 0; index < s.mStep; index++) {
          bool found = true;
          final int m2 = (base + index) & 0xFFFFFFFF;
          occupied.clear();

          for (int i = 0; i < size; i++) {
            final int h = mulOp2(values[i], m2, shift);
            if ((fixed != null && fixed.hasBit(h)) || occupied.hasBit(h)) {
              found = false;
              break;
            }
            occupied.setBit(h);
          }

          if (found) {
            reports.add(['found', m2, 0]);
            break;
          }
        }
    }
  }

  await replies.cancel();
  inbox.close();
}

/// `run_async()` of one search: the coordinator part (upstream's mutex).
final class _Coordinator {
  int mGlobal = 0;
  int mMaxGlobal = 0x7FFFFFFF;
  final int mStep;

  _Coordinator(this.mStep);

  void stopWorkers() => mGlobal = 0xFFFFFFFF;

  int nextMultiplierBase() {
    if (mGlobal == 0xFFFFFFFF) return 0xFFFFFFFF;

    final int m1Base = mGlobal;
    mGlobal = (mGlobal + mStep) & 0xFFFFFFFF;
    if (mGlobal >= mMaxGlobal) mGlobal = 0xFFFFFFFF;

    return m1Base;
  }

  void resetMultiplier(int bucketCount, [bool guessMaxGlobal = false]) {
    mGlobal = 0;
    final int t = countTrailingBits(bucketCount);
    if (t <= 5 || !guessMaxGlobal) {
      mMaxGlobal = 0x7FFFFFFF;
    } else {
      mMaxGlobal = 0xFFFFFFFF >>> (t - 5);
    }
  }

  /// Runs [threadCount] workers; [onReport] handles the reports (in the
  /// coordinator, like upstream's critical sections) and [globalBest]
  /// returns the value sent with each range.
  Future<void> runAsync(
      _WorkerSetup Function(SendPort port) setup,
      int threadCount,
      void Function(List<Object?> report) onReport,
      int Function() globalBest) async {
    final Completer<void> done = Completer<void>();
    final List<ReceivePort> ports = [];
    int running = threadCount;

    for (int i = 0; i < threadCount; i++) {
      final ReceivePort port = ReceivePort();
      ports.add(port);
      SendPort? reply;
      port.listen((Object? message) {
        final List<Object?> m = message! as List<Object?>;
        if (m[0] == 'hello') {
          reply = m[1]! as SendPort;
          return;
        }
        // 'next': the reports of the worker's last range, then a new range.
        for (final Object? r in m[1]! as List<Object?>) {
          onReport(r! as List<Object?>);
        }
        final int base = nextMultiplierBase();
        reply!.send([base, globalBest()]);
        if (base == 0xFFFFFFFF && --running == 0) done.complete();
      });
      await Isolate.spawn(_workerMain, setup(port.sendPort));
    }

    await done.future;
    for (final ReceivePort port in ports) {
      port.close();
    }
  }
}

// Hash Function Finder
// ====================

/// `Finder`.
final class Finder {
  final Uint32List _values;
  final int _size;
  final HashFunction hf = HashFunction();

  /// Upstream's `thread_count` (30).
  final int threadCount;

  /// Where the finder prints its progress (`printf()`).
  final void Function(String text) out;

  Finder(List<int> values, int size, {this.threadCount = 30, required this.out})
      : _values = Uint32List.fromList(values.sublist(0, size)),
        _size = size;

  Future<bool> findHashFunction(int bucketCount1) async {
    const int mStep = 0x00100000;

    final _Coordinator c = _Coordinator(mStep);

    int bestCollisions = 0xFFFFFFFF;
    int bucketCount2 = 0;

    out('Finder::find_hash_function() - Trying to find a first hash function '
        'for $_size values [$bucketCount1 buckets]\n');
    bestCollisions = 0xFFFFFFFF;
    c.resetMultiplier(bucketCount1, true);

    final int shift1 = 32 - countTrailingBits(bucketCount1);

    String hex8(int v) => v.toRadixString(16).toUpperCase().padLeft(8, '0');

    await c.runAsync(
        (SendPort port) => _WorkerSetup(
            _Search.first, port, _values, bucketCount1, shift1, mStep, null),
        threadCount, (List<Object?> r) {
      final int m1 = r[1]! as int;
      final int collisions = r[2]! as int;
      if (r[0] == 'third') {
        out('  Found 0x${hex8(m1)} (collisions=$collisions) - no third '
            'collision\n');
        return;
      }
      if (collisions < bestCollisions) {
        hf.params[0].used = true;
        hf.params[0].multiplier = m1;
        hf.params[0].shift = shift1;

        bestCollisions = collisions;
        out('  Found 0x${hex8(m1)} (collisions=$collisions)\n');

        if (collisions == 0) c.stopWorkers();
      }
    }, () => bestCollisions);

    out('Finder::find_hash_function() - Found a hash function with '
        '$bestCollisions collision(s)\n');
    final List<(int, int)> remainingPairs = [];
    final List<int> remainingValues = [];

    final BitArray occupied1 = BitArray()..resize(bucketCount1);

    {
      for (int i = 0; i < _size; i++) {
        final int index =
            ((_values[i] * hf.params[0].multiplier) & 0xFFFFFFFF) >>>
                hf.params[0].shift;
        if (occupied1.hasBit(index)) {
          remainingPairs.add((_values[i], i));
          remainingValues.add(_values[i]);
        } else {
          occupied1.setBit(index);
        }
      }
    }

    // Try to find another hash function that would use the same table.
    bool m2Found = false;
    bool m2SameBucketTable = false;

    // Don't create a secondary hash table for 1 value.
    if (remainingValues.length == 1) {
      hf.remaining = remainingPairs;
      m2Found = true;
    }

    if (!m2Found && bestCollisions > 0) {
      out('Finder::find_hash_function() - Trying to find a second hash '
          'function using the same bucket list [$bucketCount1 buckets]\n');

      c.resetMultiplier(bucketCount1);
      final Uint32List remaining = Uint32List.fromList(remainingValues);
      await c.runAsync(
          (SendPort port) => _WorkerSetup(_Search.secondSameTable, port,
              remaining, bucketCount1, shift1, mStep, occupied1.words),
          threadCount, (List<Object?> r) {
        if (!m2Found) {
          out('FOUND\n');
          m2Found = true;
          m2SameBucketTable = true;
          c.stopWorkers();

          hf.params[1].used = true;
          hf.params[1].multiplier = r[1]! as int;
          hf.params[1].shift = shift1;
        }
      }, () => 0);
    }

    // Reset the global multiplier - we want to start from zero again, to
    // find the second hash function M.
    if (!m2Found && bestCollisions > 0) {
      bucketCount2 = alignUpToPowerOf2(bestCollisions);
      for (;;) {
        out('Finder::find_hash_function() - Trying to find a second hash '
            'function [$bucketCount2 buckets]\n');

        c.resetMultiplier(bucketCount2);
        final int shift2 = 32 - countTrailingBits(bucketCount2);
        final Uint32List remaining = Uint32List.fromList(remainingValues);

        await c.runAsync(
            (SendPort port) => _WorkerSetup(_Search.second, port, remaining,
                bucketCount2, shift2, mStep, null),
            threadCount, (List<Object?> r) {
          if (!m2Found) {
            m2Found = true;
            c.stopWorkers();

            hf.params[1].used = true;
            hf.params[1].multiplier = r[1]! as int;
            hf.params[1].shift = shift2;
          }
        }, () => 0);

        if (m2Found) break;
        bucketCount2 *= 2;
      }
    }

    // Build tables.
    {
      final BitArray occupied = BitArray();
      final List<int> remainingIndexes = [];

      occupied.resize(bucketCount1);
      hf.params[0].table = List<int>.filled(bucketCount1, 0xFFFFFFFF);
      hf.params[1].table = List<int>.filled(bucketCount2, 0xFFFFFFFF);

      {
        final List<int> table = hf.params[0].table;
        for (int i = 0; i < _size; i++) {
          final int index1 =
              ((_values[i] * hf.params[0].multiplier) & 0xFFFFFFFF) >>>
                  hf.params[0].shift;
          if (!occupied.hasBit(index1)) {
            table[index1] = i;
            occupied.setBit(index1);
          } else {
            remainingIndexes.add(i);
          }
        }
      }

      if (m2SameBucketTable || bucketCount2 != 0) {
        final List<int> table =
            m2SameBucketTable ? hf.params[0].table : hf.params[1].table;
        for (final int i in remainingIndexes) {
          final int index2 =
              ((_values[i] * hf.params[1].multiplier) & 0xFFFFFFFF) >>>
                  hf.params[1].shift;
          if (table[index2] == 0xFFFFFFFF) table[index2] = i;
        }
      }
    }

    return bestCollisions != 0xFFFFFFFF;
  }

  Future<bool> findSolution() async {
    int bucketCount = alignUpToPowerOf2(_size);
    for (;;) {
      if (await findHashFunction(bucketCount)) return true;

      bucketCount <<= 1;
      if (bucketCount > _size * 8) return false;
    }
  }
}
