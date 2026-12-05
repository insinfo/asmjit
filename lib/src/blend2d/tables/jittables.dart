// Port of the SIMD part of blend2d/tables/tables_p.h: `bl::CommonTable`
// derives from asmjit's `ujit::VecConstTable` when Blend2D is built with JIT,
// so that generated pipelines address all their constants through one
// register. The layout (field order, sizes and alignments) is upstream's, on
// x86 (`VecConstNative` = 32 bytes, X86-only fields) and on AArch64
// (`VecConstNative` = 16 bytes), so the displacements in generated code are
// upstream's; the scalar tables are the same data as tables.dart.

// ignore_for_file: non_constant_identifier_names

import 'dart:typed_data';

import '../../asmjit/ujit/vecconsttable.dart';
import 'tables.dart';

Uint8List _u64s(List<int> v) {
  final d = ByteData(v.length * 8);
  for (var i = 0; i < v.length; i++) {
    d.setUint64(i * 8, v[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

Uint8List _u32s(List<int> v) {
  final d = ByteData(v.length * 4);
  for (var i = 0; i < v.length; i++) {
    d.setUint32(i * 4, v[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

Uint8List _u16s(List<int> v) {
  final d = ByteData(v.length * 2);
  for (var i = 0; i < v.length; i++) {
    d.setUint16(i * 2, v[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

Uint8List _f32s(List<double> v) {
  final d = ByteData(v.length * 4);
  for (var i = 0; i < v.length; i++) {
    d.setFloat32(i * 4, v[i], Endian.little);
  }
  return d.buffer.asUint8List();
}

VecConst _n64(String name, int v) => VecConst.native64(name, v);
VecConst _n32(String name, int v) => VecConst.native32(name, v);

/// `VecConstNative<uint64_t> {{ REPEAT_128B(lo, hi) }}`.
VecConst _n128(String name, int lo, int hi) =>
    VecConst.native128x64(name, hi, lo);

/// `VecConst128<uint64_t> {{ lo, hi }}`.
VecConst _v128(String name, int lo, int hi) => VecConst.v128x64(name, hi, lo);

/// The SIMD constants of `bl::CommonTable` (`common_table`) as a
/// `VecConstTable` derived struct: [x86] for x86 targets and [a64] for
/// AArch64. The constants of the base `VecConstTable` are its static fields
/// ([VecConstTable.p_0000000000000000]...) and are also exposed here, so
/// `ct.p_...` works for every constant as upstream's `ct.p_...`.
final class JitCommonTable extends VecConstTable {
  // Base constants (`asmjit::ujit::VecConstTable`)
  // ----------------------------------------------

  VecConst get p_0000000000000000 => VecConstTable.p_0000000000000000;
  VecConst get p_FFFFFFFFFFFFFFFF => VecConstTable.p_FFFFFFFFFFFFFFFF;
  VecConst get p_8080808080808080 => VecConstTable.p_8080808080808080;
  VecConst get p_8000800080008000 => VecConstTable.p_8000800080008000;
  VecConst get p_8000000080000000 => VecConstTable.p_8000000080000000;
  VecConst get p_8000000000000000 => VecConstTable.p_8000000000000000;
  VecConst get p_7F7F7F7F7F7F7F7F => VecConstTable.p_7F7F7F7F7F7F7F7F;
  VecConst get p_7FFF7FFF7FFF7FFF => VecConstTable.p_7FFF7FFF7FFF7FFF;
  VecConst get p_7FFFFFFF7FFFFFFF => VecConstTable.p_7FFFFFFF7FFFFFFF;
  VecConst get p_7FFFFFFFFFFFFFFF => VecConstTable.p_7FFFFFFFFFFFFFFF;
  VecConst get p_0100010001000100 => VecConstTable.p_0100010001000100;
  VecConst get p_00FF00FF00FF00FF => VecConstTable.p_00FF00FF00FF00FF;
  VecConst get p_0F0F0F0F0F0F0F0F => VecConstTable.p_0F0F0F0F0F0F0F0F;
  VecConst get p_1010101010101010 => VecConstTable.p_1010101010101010;
  VecConst get p_FFFFFFFF00000000 => VecConstTable.p_FFFFFFFF00000000;
  VecConst get p_0000800000008000 => VecConstTable.p_0000800000008000;
  VecConst get sign32_scalar => VecConstTable.sign32_scalar;
  VecConst get sign64_scalar => VecConstTable.sign64_scalar;
  VecConst get f32_0_5_minus_1ulp => VecConstTable.f32_0_5_minus_1ulp;
  VecConst get f32_0_5 => VecConstTable.f32_0_5;
  VecConst get f32_1 => VecConstTable.f32_1;
  VecConst get f32_round_magic => VecConstTable.f32_round_magic;
  VecConst get f64_0_5_minus_1ulp => VecConstTable.f64_0_5_minus_1ulp;
  VecConst get f64_0_5 => VecConstTable.f64_0_5;
  VecConst get f64_1 => VecConstTable.f64_1;
  VecConst get f64_round_magic => VecConstTable.f64_round_magic;

  // 128-bit and 256-bit Constants
  // -----------------------------

  static final VecConst _p_007F007F007F007F =
      _n64('p_007F007F007F007F', 0x007F007F007F007F);
  static final VecConst _p_0080008000800080 =
      _n64('p_0080008000800080', 0x0080008000800080);
  static final VecConst _p_0101010101010101 =
      _n64('p_0101010101010101', 0x0101010101010101);
  static final VecConst _p_0200020002000200 =
      _n64('p_0200020002000200', 0x0200020002000200);
  static final VecConst _p_3030303030303030 =
      _n64('p_3030303030303030', 0x3030303030303030);
  static final VecConst _p_0000010000000100 =
      _n64('p_0000010000000100', 0x0000010000000100);
  static final VecConst _p_0000020000000200 =
      _n64('p_0000020000000200', 0x0000020000000200);
  static final VecConst _p_0002000000020000 =
      _n64('p_0002000000020000', 0x0002000000020000);
  static final VecConst _p_00FFFFFF00FFFFFF =
      _n64('p_00FFFFFF00FFFFFF', 0x00FFFFFF00FFFFFF);
  static final VecConst _p_0101000001010000 =
      _n64('p_0101000001010000', 0x0101000001010000);
  static final VecConst _p_FF000000FF000000 =
      _n64('p_FF000000FF000000', 0xFF000000FF000000);
  static final VecConst _p_FFFF0000FFFF0000 =
      _n64('p_FFFF0000FFFF0000', 0xFFFF0000FFFF0000);
  static final VecConst _p_000000FF00FF00FF =
      _n64('p_000000FF00FF00FF', 0x000000FF00FF00FF);
  static final VecConst _p_0000800000000000 =
      _n64('p_0000800000000000', 0x0000800000000000);
  static final VecConst _p_0000FFFFFFFFFFFF =
      _n64('p_0000FFFFFFFFFFFF', 0x0000FFFFFFFFFFFF);
  static final VecConst _p_00FF000000000000 =
      _n64('p_00FF000000000000', 0x00FF000000000000);
  static final VecConst _p_0101010100000000 =
      _n64('p_0101010100000000', 0x0101010100000000);
  static final VecConst _p_FFFF000000000000 =
      _n64('p_FFFF000000000000', 0xFFFF000000000000);
  static final VecConst _p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0 = _n128(
      'p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0', 0xFFFFFFFFFFFFFFFF, 0x00000000FFFFFFFF);
  static final VecConst _u32_0_1_2_3 =
      _n128('u32_0_1_2_3', 0x0000000100000000, 0x0000000300000002);
  static final VecConst _u32_4_4_4_4 = _n32('u32_4_4_4_4', 4);
  static final VecConst _f32_4 = _n32('f32_4', 0x40800000);
  static final VecConst _f32_8 = _n32('f32_8', 0x41000000);
  static final VecConst _f32_16 = _n32('f32_16', 0x41800000);
  static final VecConst _f32_255 = _n32('f32_255', 0x437F0000);
  static final VecConst _f32_1e_m3 = _n32('f32_1e_m3', 0x3A83126F);
  static final VecConst _f32_1e_m20 = _n32('f32_1e_m20', 0x1E3CE508);
  static final VecConst _f32_1div255 = _n32('f32_1div255', 0x3B808081);
  static final VecConst _f32_increments = VecConst.raw(
      'f32_increments', _f32s([for (var i = 0; i < 16; i++) i.toDouble()]),
      alignment: 64);
  static final VecConst _f64_4 = _n64('f64_4', 0x4010000000000000);
  static final VecConst _f64_1e_m20 = _n64('f64_1e_m20', 0x3BC79CA10C924223);
  static final VecConst _f64_m1 = _n64('f64_m1', 0xBFF0000000000000);
  static final VecConst _f64_4_8 =
      _n128('f64_4_8', 0x4010000000000000, 0x4020000000000000);
  static final VecConst _f64_8_4 =
      _n128('f64_8_4', 0x4020000000000000, 0x4010000000000000);

  // 128-bit and 256-bit VPSHUFB (X86) and TBL (ARM) predicates
  // ----------------------------------------------------------

  static final VecConst _swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0 = _n128(
      'swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0',
      0xff03ff03ff03ff03,
      0xff07ff07ff07ff07);
  static final VecConst _swizu8_xxxxxxx1xxxxxxx0_to_zzzzzzzz11110000 = _n128(
      'swizu8_xxxxxxx1xxxxxxx0_to_zzzzzzzz11110000',
      0x0808080800000000,
      0xffffffffffffffff);
  static final VecConst _swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0 = _n128(
      'swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0',
      0xff00ff00ff00ff00,
      0xff08ff08ff08ff08);
  static final VecConst _swizu8_xxx3xxx2xxx1xxx0_to_3210321032103210 = _n128(
      'swizu8_xxx3xxx2xxx1xxx0_to_3210321032103210',
      0x0C0804000C080400,
      0x0C0804000C080400);
  static final VecConst _swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000 = _n128(
      'swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000',
      0x0404040400000000,
      0x0C0C0C0C08080808);
  static final VecConst _swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0 = _n128(
      'swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0',
      0xff04ff04ff00ff00,
      0xff0Cff0Cff08ff08);
  static final VecConst _swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000 = _n128(
      'swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000',
      0x0202020200000000,
      0x0606060604040404);
  static final VecConst _swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0 = _n128(
      'swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0',
      0xff00ff00ff00ff00,
      0xff01ff01ff01ff01);
  static final VecConst _swizu8_xx76xx54xx32xx10_to_7654321076543210 = _n128(
      'swizu8_xx76xx54xx32xx10_to_7654321076543210',
      0x0D0C090805040100,
      0x0D0C090805040100);
  static final VecConst _swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0 = _n128(
      'swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0',
      0xff0Bff0Bff0Bff0B,
      0xff0fff0fff0fff0f);
  static final VecConst _swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210 = _n128(
      'swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210',
      0xffffffff0F0B0703,
      0xffffffffffffffff);
  static final VecConst _swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000 = _n128(
      'swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000',
      0x0707070703030303,
      0x0F0F0F0F0B0B0B0B);
  static final VecConst _swizu8_32xxxxxx10xxxxxx_to_3232323210101010 = _n128(
      'swizu8_32xxxxxx10xxxxxx_to_3232323210101010',
      0x0706070607060706,
      0x0F0E0F0E0F0E0F0E);
  static final VecConst _swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000 = _n128(
      'swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000',
      0x0E0E0E0E06060606,
      0x0E0E0E0E06060606);
  static final VecConst _swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0 = _n128(
      'swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0',
      0xff0Bff0Aff09ff08,
      0xff0fff0Eff0Dff0C);
  static final VecConst _swizu8_xxxxxxxxxxxx3210_to_3333222211110000 = _n128(
      'swizu8_xxxxxxxxxxxx3210_to_3333222211110000',
      0x0101010100000000,
      0x0303030302020202);
  static final VecConst _swizu8_xxxxxxxx3210xxxx_to_3333222211110000 = _n128(
      'swizu8_xxxxxxxx3210xxxx_to_3333222211110000',
      0x0505050504040404,
      0x0707070706060606);
  static final VecConst _swizu8_xxxx3210xxxxxxxx_to_3333222211110000 = _n128(
      'swizu8_xxxx3210xxxxxxxx_to_3333222211110000',
      0x0909090908080808,
      0x0B0B0B0B0A0A0A0A);
  static final VecConst _swizu8_3210xxxxxxxxxxxx_to_3333222211110000 = _n128(
      'swizu8_3210xxxxxxxxxxxx_to_3333222211110000',
      0x0D0D0D0D0C0C0C0C,
      0x0F0F0F0F0E0E0E0E);
  static final VecConst _swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0 = _n128(
      'swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0',
      0xff03ff03ff03ff03,
      0xff0Bff0Bff0Bff0B);

  // X86 only.
  static final VecConst _permu8_a8_to_rgba32_pc = VecConst.raw(
      'permu8_a8_to_rgba32_pc',
      _u64s(const [
        0x0101010100000000, 0x0303030302020202, //
        0x0505050504040404, 0x0707070706060606, //
        0x0909090908080808, 0x0B0B0B0B0A0A0A0A, //
        0x0D0D0D0D0C0C0C0C, 0x0F0F0F0F0E0E0E0E, //
      ]),
      alignment: 64);
  static final VecConst _permu8_a8_to_rgba32_pc_second = VecConst.raw(
      'permu8_a8_to_rgba32_pc_second',
      _u64s(const [
        0x1111111110101010, 0x1313131312121212, //
        0x1515151514141414, 0x1717171716161616, //
        0x1919191918181818, 0x1B1B1B1B1A1A1A1A, //
        0x1D1D1D1D1C1C1C1C, 0x1F1F1F1F1E1E1E1E, //
      ]),
      alignment: 64);
  static final VecConst _permu8_a8_to_rgba32_uc = VecConst.raw(
      'permu8_a8_to_rgba32_uc',
      _u64s(const [
        0xff00ff00ff00ff00, 0xff01ff01ff01ff01, //
        0xff02ff02ff02ff02, 0xff03ff03ff03ff03, //
        0xff04ff04ff04ff04, 0xff05ff05ff05ff05, //
        0xff06ff06ff06ff06, 0xff07ff07ff07ff07, //
      ]),
      alignment: 64);
  static final VecConst _permu8_4xa8_lo_to_rgba32_uc = VecConst.raw(
      'permu8_4xa8_lo_to_rgba32_uc',
      _u64s(const [
        0x0100010001000100, 0x0302030203020302, //
        0x0504050405040504, 0x0706070607060706, //
        0x1110111011101110, 0x1312131213121312, //
        0x1514151415141514, 0x1716171617161716, //
      ]),
      alignment: 64);
  static final VecConst _permu8_4xu8_lo_to_rgba32_uc = VecConst.raw(
      'permu8_4xu8_lo_to_rgba32_uc',
      _u64s(const [
        0x0100010001000100, 0x0302030203020302, //
        0x0504050405040504, 0x0706070607060706, //
        0x0908090809080908, 0x0B0A0B0A0B0A0B0A, //
        0x0D0C0D0C0D0C0D0C, 0x0F0E0F0E0F0E0F0E, //
      ]),
      alignment: 64);
  static final VecConst _permu8_pc_to_pa = VecConst.raw(
      'permu8_pc_to_pa',
      _u64s(const [
        0x1C1814100C080400, 0x3C3834302C282420, //
        0x5C5854504C484440, 0x7C7874706C686460, //
        0xffffffffffffffff, 0xffffffffffffffff, //
        0xffffffffffffffff, 0xffffffffffffffff, //
      ]),
      alignment: 64);
  static final VecConst _permu16_pc_to_ua = VecConst.raw(
      'permu16_pc_to_ua', _u16s([for (var i = 0; i < 32; i++) i * 2 + 1]),
      alignment: 64);
  static final VecConst _swizu8_dither_rgba64_lo_x86 = VecConst.raw(
      'swizu8_dither_rgba64_lo',
      _u64s(const [
        0xffffff00ff00ff00, 0xffffff01ff01ff01, //
        0xffffff02ff02ff02, 0xffffff03ff03ff03, //
        0xffffff04ff04ff04, 0xffffff05ff05ff05, //
        0xffffff06ff06ff06, 0xffffff07ff07ff07, //
      ]),
      alignment: 64);
  static final VecConst _swizu8_dither_rgba64_hi_x86 = VecConst.raw(
      'swizu8_dither_rgba64_hi',
      _u64s(const [
        0xffffff08ff08ff08, 0xffffff09ff09ff09, //
        0xffffff0Aff0Aff0A, 0xffffff0Bff0Bff0B, //
        0xffffff0Cff0Cff0C, 0xffffff0Dff0Dff0D, //
        0xffffff0Eff0Eff0E, 0xffffff0Fff0Fff0F, //
      ]),
      alignment: 64);
  static final VecConst _permu32_fix_2x_pack_avx2 = VecConst.raw(
      'permu32_fix_2x_pack_avx2', _u32s(const [0, 4, 1, 5, 2, 6, 3, 7]),
      alignment: 32);

  // AArch64 only.
  static final VecConst _swizu8_dither_rgba64_lo_a64 =
      _v128('swizu8_dither_rgba64_lo', 0xffffff00ff00ff00, 0xffffff01ff01ff01);
  static final VecConst _swizu8_dither_rgba64_hi_a64 =
      _v128('swizu8_dither_rgba64_hi', 0xffffff08ff08ff08, 0xffffff09ff09ff09);

  static final List<VecConst> _swizu8_rotate_right = List.unmodifiable([
    for (var i = 0; i < 8; i++)
      _v128('swizu8_rotate_right[$i]', 0x0706050403020100, 0x0F0E0D0C0B0A0908)
  ]);

  // Load / Store Masks for VPMASKMOV Instruction (X86 specific)
  // -----------------------------------------------------------

  static final VecConst _k_msk64_data = VecConst.raw(
      'k_msk64_data',
      _u64s([
        for (var i = 0; i <= 64; i++)
          i == 64 ? 0xFFFFFFFFFFFFFFFF : (1 << i) - 1
      ]),
      alignment: 8);

  static final VecConst _loadstore_msk8_data = VecConst.raw(
      'loadstore_msk8_data',
      _u64s([
        for (var i = 0; i < 32 + 8 + 32 + 1; i++)
          i <= 32
              ? 0
              : i >= 40
                  ? 0xFFFFFFFFFFFFFFFF
                  : (1 << ((i - 32) * 8)) - 1
      ]),
      alignment: 8);

  static final List<VecConst> _swizu8_load_tail_0_to_16 = List.unmodifiable(() {
    const data = <List<int>>[
      [0xffffffffffffffff, 0xffffffffffffffff],
      [0xffffffffffffff00, 0xffffffffffffffff],
      [0xffffffffffff0100, 0xffffffffffffffff],
      [0xffffffffff020100, 0xffffffffffffffff],
      [0xffffffff03020100, 0xffffffffffffffff],
      [0xffffff0703020100, 0xffffffffffffffff],
      [0xffff070603020100, 0xffffffffffffffff],
      [0xff07060503020100, 0xffffffffffffffff],
      [0x0706050403020100, 0xffffffffffffffff],
      [0x0706050403020100, 0xffffffffffffff0B],
      [0x0706050403020100, 0xffffffffffff0B0A],
      [0x0706050403020100, 0xffffffffff0B0A09],
      [0x0706050403020100, 0xffffffff0B0A0908],
      [0x0706050403020100, 0xffffff0F0B0A0908],
      [0x0706050403020100, 0xffff0F0E0B0A0908],
      [0x0706050403020100, 0xff0F0E0D0B0A0908],
      [0x0706050403020100, 0x0F0E0D0C0B0A0908],
    ];
    return [
      for (var i = 0; i < data.length; i++)
        _v128('swizu8_load_tail_0_to_16[$i]', data[i][0], data[i][1])
    ];
  }());

  // Dithering Constants
  // -------------------

  static final VecConst _bayer_matrix_16x16 = VecConst.raw(
      'bayer_matrix_16x16', Uint8List.fromList(commonTable.bayerMatrix16x16),
      alignment: 1);

  // Unpremultiply Tables
  // --------------------

  static final VecConst _unpremultiply_rcp = VecConst.raw(
      'unpremultiply_rcp', _u32s(commonTable.unpremultiplyRcp),
      alignment: 4);
  static final VecConst _unpremultiply_pmaddwd_rcp = VecConst.raw(
      'unpremultiply_pmaddwd_rcp', _u32s(commonTable.unpremultiplyPmaddwdRcp),
      alignment: 4);
  static final VecConst _unpremultiply_pmaddwd_rnd = VecConst.raw(
      'unpremultiply_pmaddwd_rnd', _u32s(commonTable.unpremultiplyPmaddwdRnd),
      alignment: 4);

  // Epilog
  // ------

  static final VecConst _epilog =
      VecConst.raw('epilog', Uint8List(32), alignment: 1);

  static List<VecConst> _fields(bool x86) => [
        _p_007F007F007F007F,
        _p_0080008000800080,
        _p_0101010101010101,
        _p_0200020002000200,
        _p_3030303030303030,
        _p_0000010000000100,
        _p_0000020000000200,
        _p_0002000000020000,
        _p_00FFFFFF00FFFFFF,
        _p_0101000001010000,
        _p_FF000000FF000000,
        _p_FFFF0000FFFF0000,
        _p_000000FF00FF00FF,
        _p_0000800000000000,
        _p_0000FFFFFFFFFFFF,
        _p_00FF000000000000,
        _p_0101010100000000,
        _p_FFFF000000000000,
        _p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0,
        _u32_0_1_2_3,
        _u32_4_4_4_4,
        _f32_4,
        _f32_8,
        _f32_16,
        _f32_255,
        _f32_1e_m3,
        _f32_1e_m20,
        _f32_1div255,
        _f32_increments,
        _f64_4,
        _f64_1e_m20,
        _f64_m1,
        _f64_4_8,
        _f64_8_4,
        _swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0,
        _swizu8_xxxxxxx1xxxxxxx0_to_zzzzzzzz11110000,
        _swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0,
        _swizu8_xxx3xxx2xxx1xxx0_to_3210321032103210,
        _swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000,
        _swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0,
        _swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000,
        _swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0,
        _swizu8_xx76xx54xx32xx10_to_7654321076543210,
        _swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0,
        _swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210,
        _swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000,
        _swizu8_32xxxxxx10xxxxxx_to_3232323210101010,
        _swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000,
        _swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0,
        _swizu8_xxxxxxxxxxxx3210_to_3333222211110000,
        _swizu8_xxxxxxxx3210xxxx_to_3333222211110000,
        _swizu8_xxxx3210xxxxxxxx_to_3333222211110000,
        _swizu8_3210xxxxxxxxxxxx_to_3333222211110000,
        _swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0,
        if (x86) ...[
          _permu8_a8_to_rgba32_pc,
          _permu8_a8_to_rgba32_pc_second,
          _permu8_a8_to_rgba32_uc,
          _permu8_4xa8_lo_to_rgba32_uc,
          _permu8_4xu8_lo_to_rgba32_uc,
          _permu8_pc_to_pa,
          _permu16_pc_to_ua,
          _swizu8_dither_rgba64_lo_x86,
          _swizu8_dither_rgba64_hi_x86,
          _permu32_fix_2x_pack_avx2,
        ] else ...[
          _swizu8_dither_rgba64_lo_a64,
          _swizu8_dither_rgba64_hi_a64,
        ],
        ..._swizu8_rotate_right,
        if (x86) ...[
          _k_msk64_data,
          _loadstore_msk8_data,
        ],
        ..._swizu8_load_tail_0_to_16,
        _bayer_matrix_16x16,
        _unpremultiply_rcp,
        if (x86) ...[
          _unpremultiply_pmaddwd_rcp,
          _unpremultiply_pmaddwd_rnd,
        ],
        _epilog,
      ];

  /// Whether this is the layout of x86 targets.
  final bool isX86;

  JitCommonTable._(VecConstTable base, this.isX86)
      : super.derived(base, _fields(isX86), minStructAlignment: 64);

  /// `common_table` of an x86 build of Blend2D.
  static final JitCommonTable x86 = JitCommonTable._(VecConstTable.x86, true);

  /// `common_table` of an AArch64 build of Blend2D.
  static final JitCommonTable a64 = JitCommonTable._(VecConstTable.a64, false);

  VecConst get p_007F007F007F007F => _p_007F007F007F007F;
  VecConst get p_0080008000800080 => _p_0080008000800080;
  VecConst get p_0101010101010101 => _p_0101010101010101;
  VecConst get p_0200020002000200 => _p_0200020002000200;
  VecConst get p_3030303030303030 => _p_3030303030303030;
  VecConst get p_0000010000000100 => _p_0000010000000100;
  VecConst get p_0000020000000200 => _p_0000020000000200;
  VecConst get p_0002000000020000 => _p_0002000000020000;
  VecConst get p_00FFFFFF00FFFFFF => _p_00FFFFFF00FFFFFF;
  VecConst get p_0101000001010000 => _p_0101000001010000;
  VecConst get p_FF000000FF000000 => _p_FF000000FF000000;
  VecConst get p_FFFF0000FFFF0000 => _p_FFFF0000FFFF0000;
  VecConst get p_000000FF00FF00FF => _p_000000FF00FF00FF;
  VecConst get p_0000800000000000 => _p_0000800000000000;
  VecConst get p_0000FFFFFFFFFFFF => _p_0000FFFFFFFFFFFF;
  VecConst get p_00FF000000000000 => _p_00FF000000000000;
  VecConst get p_0101010100000000 => _p_0101010100000000;
  VecConst get p_FFFF000000000000 => _p_FFFF000000000000;
  VecConst get p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0 =>
      _p_FFFFFFFF_FFFFFFFF_FFFFFFFF_0;
  VecConst get u32_0_1_2_3 => _u32_0_1_2_3;
  VecConst get u32_4_4_4_4 => _u32_4_4_4_4;
  VecConst get f32_4 => _f32_4;
  VecConst get f32_8 => _f32_8;
  VecConst get f32_16 => _f32_16;
  VecConst get f32_255 => _f32_255;
  VecConst get f32_1e_m3 => _f32_1e_m3;
  VecConst get f32_1e_m20 => _f32_1e_m20;
  VecConst get f32_1div255 => _f32_1div255;
  VecConst get f32_increments => _f32_increments;
  VecConst get f64_4 => _f64_4;
  VecConst get f64_1e_m20 => _f64_1e_m20;
  VecConst get f64_m1 => _f64_m1;
  VecConst get f64_4_8 => _f64_4_8;
  VecConst get f64_8_4 => _f64_8_4;

  VecConst get swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0 =>
      _swizu8_xxxxxxxx1xxx0xxx_to_z1z1z1z1z0z0z0z0;
  VecConst get swizu8_xxxxxxx1xxxxxxx0_to_zzzzzzzz11110000 =>
      _swizu8_xxxxxxx1xxxxxxx0_to_zzzzzzzz11110000;
  VecConst get swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0 =>
      _swizu8_xxxxxxx1xxxxxxx0_to_z1z1z1z1z0z0z0z0;
  VecConst get swizu8_xxx3xxx2xxx1xxx0_to_3210321032103210 =>
      _swizu8_xxx3xxx2xxx1xxx0_to_3210321032103210;
  VecConst get swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000 =>
      _swizu8_xxx3xxx2xxx1xxx0_to_3333222211110000;
  VecConst get swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0 =>
      _swizu8_xxx3xxx2xxx1xxx0_to_z3z3z2z2z1z1z0z0;
  VecConst get swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000 =>
      _swizu8_xxxxxxxxx3x2x1x0_to_3333222211110000;
  VecConst get swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0 =>
      _swizu8_xxxxxxxxxxxxxx10_to_z1z1z1z1z0z0z0z0;
  VecConst get swizu8_xx76xx54xx32xx10_to_7654321076543210 =>
      _swizu8_xx76xx54xx32xx10_to_7654321076543210;
  VecConst get swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0 =>
      _swizu8_1xxx0xxxxxxxxxxx_to_z1z1z1z1z0z0z0z0;
  VecConst get swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210 =>
      _swizu8_3xxx2xxx1xxx0xxx_to_zzzzzzzzzzzz3210;
  VecConst get swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000 =>
      _swizu8_3xxx2xxx1xxx0xxx_to_3333222211110000;
  VecConst get swizu8_32xxxxxx10xxxxxx_to_3232323210101010 =>
      _swizu8_32xxxxxx10xxxxxx_to_3232323210101010;
  VecConst get swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000 =>
      _swizu8_x1xxxxxxx0xxxxxx_to_1111000011110000;
  VecConst get swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0 =>
      _swizu8_76543210xxxxxxxx_to_z7z6z5z4z3z2z1z0;
  VecConst get swizu8_xxxxxxxxxxxx3210_to_3333222211110000 =>
      _swizu8_xxxxxxxxxxxx3210_to_3333222211110000;
  VecConst get swizu8_xxxxxxxx3210xxxx_to_3333222211110000 =>
      _swizu8_xxxxxxxx3210xxxx_to_3333222211110000;
  VecConst get swizu8_xxxx3210xxxxxxxx_to_3333222211110000 =>
      _swizu8_xxxx3210xxxxxxxx_to_3333222211110000;
  VecConst get swizu8_3210xxxxxxxxxxxx_to_3333222211110000 =>
      _swizu8_3210xxxxxxxxxxxx_to_3333222211110000;
  VecConst get swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0 =>
      _swizu8_xxxx1xxxxxxx0xxx_to_z1z1z1z1z0z0z0z0;

  // X86 only (an AArch64 table doesn't contain them).
  VecConst get permu8_a8_to_rgba32_pc => _permu8_a8_to_rgba32_pc;
  VecConst get permu8_a8_to_rgba32_pc_second => _permu8_a8_to_rgba32_pc_second;
  VecConst get permu8_a8_to_rgba32_uc => _permu8_a8_to_rgba32_uc;
  VecConst get permu8_4xa8_lo_to_rgba32_uc => _permu8_4xa8_lo_to_rgba32_uc;
  VecConst get permu8_4xu8_lo_to_rgba32_uc => _permu8_4xu8_lo_to_rgba32_uc;
  VecConst get permu8_pc_to_pa => _permu8_pc_to_pa;
  VecConst get permu16_pc_to_ua => _permu16_pc_to_ua;
  VecConst get permu32_fix_2x_pack_avx2 => _permu32_fix_2x_pack_avx2;

  /// `swizu8_dither_rgba64_lo` (`VecConst512` on x86, `VecConst128` on
  /// AArch64).
  VecConst get swizu8_dither_rgba64_lo =>
      isX86 ? _swizu8_dither_rgba64_lo_x86 : _swizu8_dither_rgba64_lo_a64;

  /// `swizu8_dither_rgba64_hi` (`VecConst512` on x86, `VecConst128` on
  /// AArch64).
  VecConst get swizu8_dither_rgba64_hi =>
      isX86 ? _swizu8_dither_rgba64_hi_x86 : _swizu8_dither_rgba64_hi_a64;

  /// `swizu8_rotate_right[8]`.
  List<VecConst> get swizu8_rotate_right => _swizu8_rotate_right;

  /// `k_msk64_data[64 + 1]` (`uint64_t`, X86 only): index it with
  /// `getMemConst(k_msk64_data, i * 8)`.
  VecConst get k_msk64_data => _k_msk64_data;

  /// `loadstore_msk8_data[32 + 8 + 32 + 1]` (`VecConst64`, X86 only).
  VecConst get loadstore_msk8_data => _loadstore_msk8_data;

  /// The byte offset of `loadstore16_lo8_msk8()` in [loadstore_msk8_data]
  /// (`loadstore_msk8_data + 32`).
  int get loadstore16_lo8_msk8_offset => 32 * 8;

  /// The byte offset of `loadstore16_hi8_msk8()` in [loadstore_msk8_data]
  /// (`loadstore_msk8_data + 24`).
  int get loadstore16_hi8_msk8_offset => 24 * 8;

  /// `swizu8_load_tail_0_to_16[17]`.
  List<VecConst> get swizu8_load_tail_0_to_16 => _swizu8_load_tail_0_to_16;

  /// `bayer_matrix_16x16[16 * 16 * 2]` (`uint8_t`).
  VecConst get bayer_matrix_16x16 => _bayer_matrix_16x16;

  /// `unpremultiply_rcp[256]` (`uint32_t`).
  VecConst get unpremultiply_rcp => _unpremultiply_rcp;

  /// `unpremultiply_pmaddwd_rcp[256]` (`uint32_t`, X86 only).
  VecConst get unpremultiply_pmaddwd_rcp => _unpremultiply_pmaddwd_rcp;

  /// `unpremultiply_pmaddwd_rnd[256]` (`uint32_t`, X86 only).
  VecConst get unpremultiply_pmaddwd_rnd => _unpremultiply_pmaddwd_rnd;

  /// `epilog[32]`.
  VecConst get epilog => _epilog;
}
