// Ports of the unit tests embedded in upstream's sources (the `UNIT(...)`
// blocks run by asmjit-testing/tests/asmjit_test_runner.cpp through
// broken.cpp) for the code the port has:
//
//   support/support.cpp      UNIT(support)            alignment, bit and int
//                                                     utilities, bit vectors,
//                                                     sorting
//   support/arenalist.cpp    UNIT(arena_list)
//   support/arenatree.cpp    UNIT(arena_rbtree)       (the `--quick` count)
//   core/func.cpp            UNIT(func_signature)
//   core/codeholder.cpp      UNIT(code_holder)
//   core/operand.cpp         UNIT(operand)            Label and Imm
//   x86/x86operand.cpp       UNIT(x86_operand)        registers
//   arm/a64operand.cpp       UNIT(a64_operand)
//   x86/x86instapi.cpp       UNIT(x86_inst_api_text)  (also for AArch64,
//                                                     where upstream's
//                                                     UNIT(arm_inst_api_text)
//                                                     is a TODO)
//   x86/x86instdb.cpp        UNIT(x86_inst_db)
//
// The other blocks test what the port does not have (asmjit::String, the
// arenas, ArenaVector/ArenaHash/ArenaBitSet, the 16-byte operand layout) or
// are ported elsewhere: UNIT(const_pool) in upstream_core_test,
// UNIT(jit_allocator), UNIT(virt_mem) in jit_allocator_test, UNIT(x86_inst_
// api_cpu_features/rm_features) in x86_inst_api_test.
//
// The port's Support functions work on 64-bit values (Dart ints): the
// upstream checks of the 8/16/32-bit template instances are done with the
// 64-bit functions where the result is the same.
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/asmjit/core/radefs.dart' show supportSort;
import 'package:asmjit/src/asmjit/core/support.dart' as support;
import 'package:asmjit/src/asmjit/support/arena_list.dart';
import 'package:asmjit/src/asmjit/support/arena_tree.dart';
import 'package:asmjit/src/asmjit/support/bit_vector_ops.dart';
import 'package:asmjit/src/asmjit/x86/x86_opcode.dart' show X86Opcode;
import 'package:asmjit/src/asmjit/arm/a64_encoding_data.g.dart'
    show kA64UpInstNames;
import 'package:test/test.dart';

// UNIT(support)
// =============

void _testAlignment() {
  // Support::is_aligned()
  expect(support.isAligned(0xFFFF, 4), isFalse);
  expect(support.isAligned(0xFFF4, 4), isTrue);
  expect(support.isAligned(0xFFF8, 8), isTrue);
  expect(support.isAligned(0xFFF0, 16), isTrue);

  // Support::align_up()
  expect(support.alignUp(0xFFFF, 4), 0x10000);
  expect(support.alignUp(0xFFF4, 4), 0x0FFF4);
  expect(support.alignUp(0xFFF8, 8), 0x0FFF8);
  expect(support.alignUp(0xFFF0, 16), 0x0FFF0);
  expect(support.alignUp(0xFFF0, 32), 0x10000);

  // Support::align_up_diff()
  expect(support.alignUpDiff(0xFFFF, 4), 1);
  expect(support.alignUpDiff(0xFFF4, 4), 0);
  expect(support.alignUpDiff(0xFFF8, 8), 0);
  expect(support.alignUpDiff(0xFFF0, 16), 0);
  expect(support.alignUpDiff(0xFFF0, 32), 16);

  // Support::align_up_power_of_2()
  expect(support.alignUpPowerOf2(0x0000), 0x00000);
  expect(support.alignUpPowerOf2(0xFFFF), 0x10000);
  expect(support.alignUpPowerOf2(0xF123), 0x10000);
  expect(support.alignUpPowerOf2(0x0F00), 0x01000);
  expect(support.alignUpPowerOf2(0x0100), 0x00100);
  expect(support.alignUpPowerOf2(0x1001), 0x02000);
}

void _testBitUtils() {
  // Support::clz() / ctz() (64-bit).
  for (var i = 0; i < 64; i++) {
    expect(support.clz(1 << i), 63 - i);
  }
  for (var i = 0; i < 64; i++) {
    expect(support.ctz(1 << i), i);
  }

  // Support::popcnt()
  for (var i = 0; i < 64; i++) {
    expect(support.popcnt(1 << i), 1);
  }
  expect(support.popcnt(0x000000F0), 4);
  expect(support.popcnt(0x10101010), 4);
  expect(support.popcnt(0xFF000000), 8);
  expect(support.popcnt(0xFFFFFFF7), 31);
  expect(support.popcnt(0x7FFFFFFF), 31);

  // Support::shl() / shr() / sar()
  expect(support.shl(0x00001111, 16), 0x11110000);
  expect(support.shr(0x11110000, 16), 0x00001111);
  expect(support.sar(0xFFFF0000.toSigned(32), 16), -1);

  // Support::blsi()
  for (var i = 0; i < 64; i++) {
    expect(support.blsi(1 << i), 1 << i);
  }
  for (var i = 0; i < 63; i++) {
    expect(support.blsi(3 << i), 1 << i);
  }

  // Support::bit_mask()
  expect(support.bitMaskMany([0, 1, 7]), 0x83);
  for (var i = 0; i < 32; i++) {
    expect(support.bitMask(i), 1 << i);
  }

  // Support::bit_test()
  for (var i = 0; i < 32; i++) {
    expect(support.bitTest(1 << i, i), isTrue);
  }

  // Support::lsb_mask<uint64_t>()
  for (var i = 0; i < 64; i++) {
    var expectedBits = 0;
    for (var b = 0; b < i; b++) {
      expectedBits |= 1 << b;
    }
    expect(support.lsbMask(i), expectedBits);
  }

  // Support::fill_trailing_bits() (the uint64_t cases; the smaller types
  // give the same values).
  expect(support.fillTrailingBits(0), 0);
  expect(support.fillTrailingBits(1), 1);
  expect(support.fillTrailingBits(2), 3);
  expect(support.fillTrailingBits(3), 3);
  expect(support.fillTrailingBits(4), 7);
  expect(support.fillTrailingBits(0x80), 0xFF);
  expect(support.fillTrailingBits(0xFFFE), 0xFFFF);
  expect(support.fillTrailingBits(0x80000000), 0xFFFFFFFF);
  expect(support.fillTrailingBits(1 << 63), -1);
  expect(support.fillTrailingBits(-2), -1);
  expect(support.fillTrailingBits(-1), -1);

  // Support::is_power_of_2()
  expect(support.isPowerOf2(0), isFalse);
  expect(support.isPowerOf2(0xFF), isFalse);
  expect(support.isPowerOf2(0xFFFF), isFalse);
  expect(support.isPowerOf2(0xFFFFFFFF), isFalse);
  expect(support.isPowerOf2(-1), isFalse);
  for (var i = 0; i < 64; i++) {
    expect(support.isPowerOf2(1 << i), isTrue, reason: '1 << $i');
    expect(support.isPowerOf2((1 << i) ^ 0x001101), isFalse);
  }

  // Support::is_zero_or_power_of_2()
  expect(support.isZeroOrPowerOf2(0), isTrue);
  expect(support.isZeroOrPowerOf2(0xFF), isFalse);
  expect(support.isZeroOrPowerOf2(0xFFFF), isFalse);
  expect(support.isZeroOrPowerOf2(0xFFFFFFFF), isFalse);
  expect(support.isZeroOrPowerOf2(-1), isFalse);
  for (var i = 0; i < 64; i++) {
    expect(support.isZeroOrPowerOf2(1 << i), isTrue);
    expect(support.isZeroOrPowerOf2((1 << i) ^ 0x001101), isFalse);
  }
}

void _testIntUtils() {
  // Support::bytepack()
  final p = support.bytepack32_4x8(0x00, 0x11, 0x22, 0x33);
  expect(p & 0xFF, 0x00);
  expect((p >> 8) & 0xFF, 0x11);
  expect((p >> 16) & 0xFF, 0x22);
  expect((p >> 24) & 0xFF, 0x33);

  // Support::is_between()
  expect(support.isBetween<num>(10, 10, 20), isTrue);
  expect(support.isBetween<num>(11, 10, 20), isTrue);
  expect(support.isBetween<num>(20, 10, 20), isTrue);
  expect(support.isBetween<num>(9, 10, 20), isFalse);
  expect(support.isBetween<num>(21, 10, 20), isFalse);
  expect(support.isBetween<num>(101, 10, 20), isFalse);

  // Support::is_int_n<N>()
  void intN(int n, int x, bool expected) =>
      expect(support.isIntN(x, n), expected, reason: 'is_int_n<$n>($x)');
  intN(8, -128, true);
  intN(8, 127, true);
  intN(8, -129, false);
  intN(8, -1000, false);
  intN(8, 128, false);
  intN(8, 1000, false);
  intN(9, -256, true);
  intN(9, 255, true);
  intN(9, -257, false);
  intN(9, -1000, false);
  intN(9, 256, false);
  intN(9, 1000, false);
  intN(10, -512, true);
  intN(10, 511, true);
  intN(10, -513, false);
  intN(10, -1000, false);
  intN(10, 512, false);
  intN(10, 1000, false);
  intN(16, -32768, true);
  intN(16, 32767, true);
  intN(16, -32769, false);
  intN(16, -100000, false);
  intN(16, 32768, false);
  intN(16, 100000, false);
  intN(33, 4294967295, true);
  intN(33, -4294967296, true);
  intN(33, 4294967296, false);
  intN(33, 0x1FFFFFFFF, false);
  intN(33, 0x1FFFFFFFF + 1, false);
  intN(32, 2147483647, true);
  intN(32, -2147483647 - 1, true);
  intN(32, 2147483648, false);
  intN(32, 0xFFFFFFFF, false);
  intN(32, 0xFFFFFFFF + 1, false);

  // Support::is_uint_n<N>()
  void uintN(int n, int x, bool expected) =>
      expect(support.isUintN(x, n), expected, reason: 'is_uint_n<$n>($x)');
  uintN(8, 0, true);
  uintN(8, 255, true);
  uintN(8, 256, false);
  uintN(8, 1000, false);
  uintN(8, -1, false);
  uintN(8, -1000, false);
  uintN(9, 0, true);
  uintN(9, 511, true);
  uintN(9, 512, false);
  uintN(9, 1000, false);
  uintN(9, -1, false);
  uintN(9, -1000, false);
  uintN(10, 0, true);
  uintN(10, 1023, true);
  uintN(10, 1024, false);
  uintN(10, 10000, false);
  uintN(10, -1, false);
  uintN(10, -10000, false);
  uintN(12, 0, true);
  uintN(12, 4095, true);
  uintN(12, 4096, false);
  uintN(12, 10000, false);
  uintN(12, -1, false);
  uintN(12, -1000, false);
  uintN(16, 0, true);
  uintN(16, 65535, true);
  uintN(16, 65536, false);
  uintN(16, 100000, false);
  uintN(16, -1, false);
  uintN(16, -1000, false);
  uintN(32, 0xFFFFFFFF, true);
  uintN(32, 0xFFFFFFFF + 1, false);
  uintN(32, -1, false);
  uintN(33, 0x1FFFFFFFF, true);
  uintN(33, 0x1FFFFFFFF + 1, false);
  uintN(33, -1, false);
}

void _testBitVector() {
  // Support::bit_vector_op (uint32_t words).
  const t = BitWordType.u32;
  final vec = [0, 0, 0];
  bitVectorFill(vec, 1, 64, t);
  expect(vec, [0xFFFFFFFE, 0xFFFFFFFF, 0x00000001]);

  bitVectorClear(vec, 1, 1, t);
  expect(vec, [0xFFFFFFFC, 0xFFFFFFFF, 0x00000001]);

  bitVectorFill(vec, 0, 32, t);
  expect(vec, [0xFFFFFFFF, 0xFFFFFFFF, 0x00000001]);

  bitVectorFill(vec, 0, 96, t);
  expect(vec, [0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF]);

  bitVectorClear(vec, 1, 95, t);
  expect(vec, [0x00000001, 0x00000000, 0x00000000]);

  bitVectorClear(vec, 0, 96, t);
  expect(vec, [0, 0, 0]);

  bitVectorFill(vec, 32, 64, t);
  expect(vec, [0x00000000, 0xFFFFFFFF, 0xFFFFFFFF]);

  bitVectorSetBit(vec, 1, true, t);
  expect(vec, [0x00000002, 0xFFFFFFFF, 0xFFFFFFFF]);

  bitVectorSetBit(vec, 95, false, t);
  expect(vec, [0x00000002, 0xFFFFFFFF, 0x7FFFFFFF]);

  bitVectorClear(vec, 33, 32, t);
  expect(vec, [0x00000002, 0x00000001, 0x7FFFFFFE]);

  // Support::bit_vector_index_of
  final vec1 = [0x80000000];
  expect(bitVectorIndexOf(vec1, 0, true, t), 31);
  expect(bitVectorIndexOf(vec1, 1, true, t), 31);
  expect(bitVectorIndexOf(vec1, 31, true, t), 31);

  final vec2 = [0x00000000, 0x80000000];
  for (final start in [0, 1, 31, 32, 33, 63]) {
    expect(bitVectorIndexOf(vec2, start, true, t), 63);
  }

  final vec3 = [0x00000001, 0x00000000, 0x80000000];
  expect(bitVectorIndexOf(vec3, 0, true, t), 0);
  for (final start in [1, 2, 31, 32, 63, 64, 95]) {
    expect(bitVectorIndexOf(vec3, start, true, t), 95);
  }

  final vec4 = [for (final w in vec3) ~w & 0xFFFFFFFF];
  expect(bitVectorIndexOf(vec4, 0, false, t), 0);
  for (final start in [1, 2, 31, 32, 63, 64, 95]) {
    expect(bitVectorIndexOf(vec4, start, false, t), 95);
  }
}

void _testSorting() {
  // Support::sort() - Testing qsort of predefined arrays.
  {
    final ref = [-4, -2, -1, 0, 1, 9, 12, 13, 14, 19, 22];
    final arr = [0, 1, -1, 19, 22, 14, -4, 9, 12, 13, -2];
    supportSort<int>(arr, (a, b) => a - b);
    expect(arr, ref);
  }

  // Support::sort() - Testing qsort of artificial arrays.
  for (var size = 2; size < 200; size++) {
    final arr = [for (var i = 0; i < size; i++) size - 1 - i];
    supportSort<int>(arr, (a, b) => a - b);
    expect(arr, [for (var i = 0; i < size; i++) i]);
  }

  // Support::sort() - Testing qsort with an unstable compare function (it
  // only has to terminate: where the NaN goes is undefined).
  final arr = [1.0, 0.0, 3.0, -1.0, double.nan];
  supportSort<double>(
      arr,
      (a, b) => a < b
          ? -1
          : a > b
              ? 1
              : 0);
}

// UNIT(arena_list)
// ================

final class _MyListNode with ArenaListNode<_MyListNode> {}

void _testArenaList() {
  final list = ArenaList<_MyListNode>();

  final a = _MyListNode();
  final b = _MyListNode();
  final c = _MyListNode();
  final d = _MyListNode();

  // Append / Unlink

  // []
  expect(list.isEmpty, isTrue);

  // [A]
  list.append(a);
  expect(list.isEmpty, isFalse);
  expect(list.first, same(a));
  expect(list.last, same(a));
  expect(a.prev, isNull);
  expect(a.next, isNull);

  // [A, B]
  list.append(b);
  expect(list.first, same(a));
  expect(list.last, same(b));
  expect(a.prev, isNull);
  expect(a.next, same(b));
  expect(b.prev, same(a));
  expect(b.next, isNull);

  // [A, B, C]
  list.append(c);
  expect(list.first, same(a));
  expect(list.last, same(c));
  expect(a.prev, isNull);
  expect(a.next, same(b));
  expect(b.prev, same(a));
  expect(b.next, same(c));
  expect(c.prev, same(b));
  expect(c.next, isNull);

  // [B, C]
  list.unlink(a);
  expect(list.first, same(b));
  expect(list.last, same(c));
  expect(a.prev, isNull);
  expect(a.next, isNull);
  expect(b.prev, isNull);
  expect(b.next, same(c));
  expect(c.prev, same(b));
  expect(c.next, isNull);

  // [B]
  list.unlink(c);
  expect(list.first, same(b));
  expect(list.last, same(b));
  expect(b.prev, isNull);
  expect(b.next, isNull);
  expect(c.prev, isNull);
  expect(c.next, isNull);

  // []
  list.unlink(b);
  expect(list.isEmpty, isTrue);
  expect(list.first, isNull);
  expect(list.last, isNull);
  expect(b.prev, isNull);
  expect(b.next, isNull);

  // Prepend / Unlink

  // [A]
  list.prepend(a);
  expect(list.isEmpty, isFalse);
  expect(list.first, same(a));
  expect(list.last, same(a));
  expect(a.prev, isNull);
  expect(a.next, isNull);

  // [B, A]
  list.prepend(b);
  expect(list.first, same(b));
  expect(list.last, same(a));
  expect(b.prev, isNull);
  expect(b.next, same(a));
  expect(a.prev, same(b));
  expect(a.next, isNull);

  // InsertAfter / InsertBefore

  // [B, A, C]
  list.insertAfter(a, c);
  expect(list.first, same(b));
  expect(list.last, same(c));
  expect(b.prev, isNull);
  expect(b.next, same(a));
  expect(a.prev, same(b));
  expect(a.next, same(c));
  expect(c.prev, same(a));
  expect(c.next, isNull);

  // [B, D, A, C]
  list.insertBefore(a, d);
  expect(list.first, same(b));
  expect(list.last, same(c));
  expect(b.prev, isNull);
  expect(b.next, same(d));
  expect(d.prev, same(b));
  expect(d.next, same(a));
  expect(a.prev, same(d));
  expect(a.next, same(c));
  expect(c.prev, same(a));
  expect(c.next, isNull);

  // PopFirst / Pop

  // [D, A, C]
  expect(list.popFirst(), same(b));
  expect(b.prev, isNull);
  expect(b.next, isNull);

  expect(list.first, same(d));
  expect(list.last, same(c));
  expect(d.prev, isNull);
  expect(d.next, same(a));
  expect(a.prev, same(d));
  expect(a.next, same(c));
  expect(c.prev, same(a));
  expect(c.next, isNull);

  // [D, A]
  expect(list.pop(), same(c));
  expect(c.prev, isNull);
  expect(c.next, isNull);

  expect(list.first, same(d));
  expect(list.last, same(a));
  expect(d.prev, isNull);
  expect(d.next, same(a));
  expect(a.prev, same(d));
  expect(a.next, isNull);
}

// UNIT(arena_rbtree)
// ==================

final class _MyRBNode extends ArenaTreeNode {
  final int key;
  _MyRBNode(this.key);

  static int compare(_MyRBNode a, _MyRBNode b) => a.key - b.key;
}

/// `ArenaRBUnit::check_height()`: whether the Red-Black tree is valid.
int _checkHeight(_MyRBNode? node) {
  if (node == null) return 1;

  final ln = node.left as _MyRBNode?;
  final rn = node.right as _MyRBNode?;

  // Invalid tree.
  expect(ln == null || ln.key < node.key, isTrue);
  expect(rn == null || rn.key > node.key, isTrue);

  // Red violation.
  expect(
      !node.isRed || (!(ln?.isRed ?? false) && !(rn?.isRed ?? false)), isTrue);

  // Black violation.
  final lh = _checkHeight(ln);
  final rh = _checkHeight(rn);
  expect(lh == 0 || rh == 0 || lh == rh, isTrue);

  // Only count black links.
  return (lh != 0 && rh != 0) ? lh + (node.isRed ? 0 : 1) : 0;
}

void _testArenaRBTree() {
  // `BrokenAPI::has_arg("--quick") ? 1000 : 10000`.
  const kCount = 1000;

  final rbTree = ArenaTree<_MyRBNode>(_MyRBNode.compare);
  void verifyTree() => expect(_checkHeight(rbTree.root), greaterThan(0));

  // Inserting kCount elements to RBTree and validating each operation.
  for (var key = 0; key < kCount; key++) {
    rbTree.insert(_MyRBNode(key));
    verifyTree();
  }

  // Removing kCount elements from RBTree and validating each operation.
  int byKey(_MyRBNode node, int key) => node.key - key;
  var count = kCount;
  do {
    for (var key = 0; key < count; key++) {
      final node = rbTree.get(key, byKey);
      expect(node, isNotNull);
      expect(node!.key, key);
    }

    final node = rbTree.get(--count, byKey)!;
    rbTree.remove(node);
    verifyTree();
  } while (count != 0);

  expect(rbTree.isEmpty, isTrue);
}

// UNIT(code_holder)
// =================

void _testCodeHolder() {
  // Verifying CodeHolder::init()
  final code = CodeHolder(env: const Environment(arch: Arch.x86));
  expect(code.env.arch, Arch.x86);

  // Verifying named labels

  // Anonymous labels can have no-name (this is basically like calling
  // `code.new_label_id()`).
  code.newNamedLabel('', type: LabelType.anonymous);

  // Global labels must have a name - not providing one is an error.
  expect(
      () => code.newNamedLabel('', type: LabelType.global),
      throwsA(isA<AsmJitException>()
          .having((e) => e.code, 'code', AsmJitError.invalidLabelName)));

  // A name of a global label cannot repeat.
  final labelId1 = code.newNamedLabel('NamedLabel1').id;
  expect(
      () => code.newNamedLabel('NamedLabel1'),
      throwsA(isA<AsmJitException>()
          .having((e) => e.code, 'code', AsmJitError.labelAlreadyDefined)));
  expect(code.isLabelValid(labelId1), isTrue);
  expect(code.labelEntryOf(Label(labelId1)).name!.length, 11);
  expect(code.labelEntryOf(Label(labelId1)).name, 'NamedLabel1');
  expect(code.labelIdByName('NamedLabel1'), labelId1);

  final labelId2 = code.newNamedLabel('NamedLabel2').id;
  expect(
      () => code.newNamedLabel('NamedLabel2'),
      throwsA(isA<AsmJitException>()
          .having((e) => e.code, 'code', AsmJitError.labelAlreadyDefined)));
  expect(code.isLabelValid(labelId2), isTrue);
  expect(code.labelEntryOf(Label(labelId2)).name!.length, 11);
  expect(code.labelEntryOf(Label(labelId2)).name, 'NamedLabel2');
  expect(code.labelIdByName('NamedLabel2'), labelId2);

  // Verifying section ordering
  final section1 = code.newSection('high-priority', SectionFlags.none,
      alignment: 1, order: -1);
  expect(code.sections[1], same(section1));
  expect(code.sectionsByOrder[0], same(section1));

  final section0 = code.newSection('higher-priority', SectionFlags.none,
      alignment: 1, order: -2);
  expect(code.sections[2], same(section0));
  expect(code.sectionsByOrder[0], same(section0));
  expect(code.sectionsByOrder[1], same(section1));

  final section3 = code.newSection('low-priority', SectionFlags.none,
      alignment: 1, order: 2);
  expect(code.sections[3], same(section3));
  expect(code.sectionsByOrder[3], same(section3));
}

// `x86::Gp::kIdAx` ... (the ids of the registers).
const _kIdAx = 0;
const _kIdCx = 1;
const _kIdDx = 2;
const _kIdBx = 3;

void main() {
  group('UNIT(support)', () {
    test('alignment', _testAlignment);
    test('bit utils', _testBitUtils);
    test('int utils', _testIntUtils);
    test('bit vector', _testBitVector);
    test('sorting', _testSorting);
  });

  test('UNIT(arena_list)', _testArenaList);
  test('UNIT(arena_rbtree)', _testArenaRBTree);

  test('UNIT(func_signature)', () {
    final signature = FuncSignature()
      ..setRet(TypeId.int8)
      ..addArg(TypeId.int16)
      ..addArg(TypeId.int32);

    expect(signature,
        FuncSignature.build([TypeId.int16, TypeId.int32], TypeId.int8));
  });

  test('UNIT(code_holder)', _testCodeHolder);

  test('UNIT(operand): Label and Imm', () {
    // Checking basic functionality of Label
    const label = Label(Globals.kInvalidId);
    expect(label.id, Globals.kInvalidId);

    // Checking basic functionality of Imm
    final immValue = Imm(-42);
    expect(immValue.type, ImmType.integer);
    expect(Imm(-1).value, -1);
    expect(immValue.value, -42);
    expect(Imm(0xFFFFFFFF).value, 0xFFFFFFFF);

    final immDouble = Imm.fromDouble(0.4);
    expect(immDouble.type, ImmType.float64);
    expect(immDouble.valueAsDouble, 0.4);
    expect(immDouble, Imm.fromDouble(0.4));
  });

  test('UNIT(x86_operand): registers', () {
    // Checking basic properties of built-in X86 registers
    expect(X86Gp.r8(_kIdAx), al);
    expect(X86Gp.r8(_kIdBx), bl);
    expect(X86Gp.r8(_kIdCx), cl);
    expect(X86Gp.r8(_kIdDx), dl);

    expect(X86Gp.r8h(_kIdAx), ah);
    expect(X86Gp.r8h(_kIdBx), bh);
    expect(X86Gp.r8h(_kIdCx), ch);
    expect(X86Gp.r8h(_kIdDx), dh);

    expect(X86Gp.r16(_kIdAx), ax);
    expect(X86Gp.r16(_kIdBx), bx);
    expect(X86Gp.r16(_kIdCx), cx);
    expect(X86Gp.r16(_kIdDx), dx);

    expect(X86Gp.r32(_kIdAx), eax);
    expect(X86Gp.r32(_kIdBx), ebx);
    expect(X86Gp.r32(_kIdCx), ecx);
    expect(X86Gp.r32(_kIdDx), edx);

    expect(X86Gp.r64(_kIdAx), rax);
    expect(X86Gp.r64(_kIdBx), rbx);
    expect(X86Gp.r64(_kIdCx), rcx);
    expect(X86Gp.r64(_kIdDx), rdx);

    expect(X86Gp.r8(_kIdAx), isNot(dl));
    expect(X86Gp.r16(_kIdBx), isNot(cx));
    expect(X86Gp.r32(_kIdCx), isNot(ebx));
    expect(X86Gp.r64(_kIdDx), isNot(rax));

    // Checking if x86::reg(...) matches built-in IDs
    expect(X86Gp.r8(5), bpl);
    expect(X86Gp.r16(5), bp);
    expect(X86Gp.r32(5), ebp);
    expect(X86Gp.r64(5), rbp);
    expect(const X86KReg(5), k5);
    expect(const X86Xmm(5), xmm5);
    expect(const X86Ymm(5), ymm5);
    expect(const X86Zmm(5), zmm5);

    // Checking x86::Gp register properties
    expect(eax.id, 0);
    expect(eax.size, 4);
    expect(eax.type, RegType.gp32);
    expect(eax.group, RegGroup.gp);

    expect(rax.id, 0);
    expect(rax.size, 8);
    expect(rax.type, RegType.gp64);
    expect(rax.group, RegGroup.gp);

    // Checking x86::Vec register properties
    expect(xmm4.id, 4);
    expect(xmm4.size, 16);
    expect(xmm4.type, RegType.vec128);
    expect(xmm4.group, RegGroup.vec);

    expect(ymm5.id, 5);
    expect(ymm5.size, 32);
    expect(ymm5.type, RegType.vec256);
    expect(ymm5.group, RegGroup.vec);

    expect(zmm6.id, 6);
    expect(zmm6.size, 64);
    expect(zmm6.type, RegType.vec512);
    expect(zmm6.group, RegGroup.vec);

    // Converts a VEC register to another size, but keeps the ID.
    expect(xmm7.ymm, ymm7);
    expect(xmm7.zmm, zmm7);
    expect(ymm7.xmm, xmm7);
    expect(ymm7.zmm, zmm7);
    expect(zmm7.xmm, xmm7);
    expect(zmm7.ymm, ymm7);

    // Checking x86::Mm register properties
    const mm2 = X86Mm(2);
    expect(mm2.id, 2);
    expect(mm2.size, 8);
    expect(mm2.type, RegType.x86Mm);
    expect(mm2.group, RegGroup.extra); // RegGroup::kX86_MM

    // Checking x86::KReg register properties
    expect(k3.id, 3);
    expect(k3.type, RegType.mask);
    expect(k3.group, RegGroup.mask);

    // Checking x86::St register properties
    const st1 = X86St(1);
    expect(st1.id, 1);
    expect(st1.size, 10);
    expect(st1.type, RegType.x86St);
    expect(st1.group, RegGroup.x86St);
  });

  test('UNIT(a64_operand)', () {
    // Checking if a64::reg(...) matches built-in IDs
    expect(const A64Gp(5, 32), w5);
    expect(const A64Gp(5, 64), x5);

    // Checking Gp register properties
    expect(w0.id, 0);
    expect(x0.id, 0);
    expect(wzr.id, A64Gp.kIdZr);
    expect(xzr.id, A64Gp.kIdZr);
    expect(wsp.id, A64Gp.kIdSp);
    expect(const A64Gp(31, 64).id, A64Gp.kIdSp); // sp
    expect(w0.size, 4);
    expect(x0.size, 8);
    expect(w0.type, RegType.gp32);
    expect(x0.type, RegType.gp64);
    expect(w0.group, RegGroup.gp);
    expect(x0.group, RegGroup.gp);

    // Checking Vec register properties
    expect(v0.type, RegType.vec128);
    expect(d0.type, RegType.vec64);
    expect(s0.type, RegType.vec32);
    expect(v0.h.type, RegType.vec16);
    expect(v0.b.type, RegType.vec8);

    for (final r in [v0, d0, s0, v0.h, v0.b]) {
      expect(r.group, RegGroup.vec);
    }

    // Checking Vec register element[] access
    final vd1 = v15.d2.at(4, 1); // v15.d(1)
    expect(vd1.type, RegType.vec128);
    expect(vd1.group, RegGroup.vec);
    expect(vd1.id, 15);
    expect(vd1.elementType, 4); // VecElementType::kD
    expect(vd1.elementIndex, 1);

    final vs3 = v15.at(3, 3); // v15.s(3)
    expect(vs3.type, RegType.vec128);
    expect(vs3.group, RegGroup.vec);
    expect(vs3.id, 15);
    expect(vs3.elementType, 3); // VecElementType::kS
    expect(vs3.elementIndex, 3);

    final vb4 = v15.at(5, 3); // v15.b4(3)
    expect(vb4.type, RegType.vec128);
    expect(vb4.group, RegGroup.vec);
    expect(vb4.id, 15);
    expect(vb4.elementType, 5); // VecElementType::kB4
    expect(vb4.elementIndex, 3);
  });

  test('UNIT(x86_inst_api_text): all instructions match their names', () {
    // The ids of upstream (the port's database also has instructions of
    // isa_x86.json upstream does not define).
    for (var a = 0; a < kX86InstDb.length; a++) {
      final name = kX86InstDb[a].name;
      if (name.isEmpty || !x86IsDefinedId(a)) continue;
      final b = InstAPI.stringToInstId(Arch.x64, name);
      expect(b, a,
          reason: 'Instructions do not match "$name" (#$a) != '
              '"${b >= 0 ? kX86InstDb[b].name : ''}" (#$b)');
    }
  });

  test('AArch64 instructions match their names (arm_inst_api_text)', () {
    // Upstream's UNIT(arm_inst_api_text) is a TODO; its string_to_inst_id()
    // fails for 219 names (see upstream_core_test), the port's finds all.
    for (var upId = 1; upId < kA64UpInstNames.length; upId++) {
      final name = A64Formatter.upstreamInstName(upId);
      final id = InstAPI.stringToInstId(Arch.aarch64, name);
      expect(id, isNot(InstAPI.kIdNone), reason: name);
    }
  });

  test('UNIT(x86_inst_db)', () {
    // Cross-validate prefixes.
    expect(X86EmitOptions.kX86_Rex, 0x40000000,
        reason: 'REX prefix must be at 0x40000000');
    expect(X86EmitOptions.kX86_Evex, 0x00001000,
        reason: 'EVEX prefix must be at 0x00001000');

    // These could be combined together to form a valid REX prefix, they
    // must match.
    expect(X86EmitOptions.kX86_OpCodeB, X86Opcode.kB);
    expect(X86EmitOptions.kX86_OpCodeX, X86Opcode.kX);
    expect(X86EmitOptions.kX86_OpCodeR, X86Opcode.kR);
    expect(X86EmitOptions.kX86_OpCodeW, X86Opcode.kW);

    final rexRb = (X86Opcode.kR >> X86Opcode.kREX_Shift) |
        (X86Opcode.kB >> X86Opcode.kREX_Shift) |
        0x40;
    final rexRw = (X86Opcode.kR >> X86Opcode.kREX_Shift) |
        (X86Opcode.kW >> X86Opcode.kREX_Shift) |
        0x40;

    expect(rexRb, 0x45,
        reason: 'Opcode::kR|B must form a valid REX prefix (0x45)');
    expect(rexRw, 0x4C,
        reason: 'Opcode::kR|W must form a valid REX prefix (0x4C)');
  });
}
