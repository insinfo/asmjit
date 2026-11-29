// Port of blend2d/core/compopinfo_p.h, compopinfo.cpp and
// compopsimplifyimpl_p.h: per-operator flags ([compOpInfoTable]) and the
// simplification of a composition operator for a destination/source format
// pair ([compOpSimplifyInfoTable]).
//
// The simplification table needs the `Pipeline::Signature` masks of
// blend2d/pipeline/pipedefs_p.h. The pipeline module isn't ported yet, so
// [PipelineSignatureMasks] defines only those three masks here: the pipeline
// agent must move them to pipeline/pipedefs.dart (into its `Signature`) and
// make this file import them from there. `FormatExt` comes from format.dart
// (format_p.h).
//
// Upstream builds both tables at compile time (constexpr generators); the
// port builds them with the same generators once, at first use.

import 'dart:typed_data';

import 'compop.dart';
import 'format.dart' show BLFormat, FormatExt, kFormatExtCount;

/// The `Pipeline::Signature::Masks` used by [CompOpSimplifyInfo] (see the
/// file comment: these belong to pipeline/pipedefs).
abstract final class PipelineSignatureMasks {
  static const int kMaskDstFormat = 0x0000000F; // (4 bits)
  static const int kMaskSrcFormat = 0x000000F0; // (4 bits)
  static const int kMaskCompOp = 0x00003F00; // (6 bits)
}

/// `bl::CompOpInfo` - information about a composition operator.
extension type const CompOpInfo(int _flags) {
  /// `flags()` ([CompOpFlags]).
  int get flags => _flags;
}

/// `CompOpInfoGen::value()` (compopinfo.cpp).
int _compOpInfoGen(int op) {
  const int kTypeA = CompOpFlags.kTypeA;
  const int kTypeB = CompOpFlags.kTypeB;
  const int kTypeC = CompOpFlags.kTypeC;
  const int kDc = CompOpFlags.kDc;
  const int kDa = CompOpFlags.kDa;
  const int kSc = CompOpFlags.kSc;
  const int kSa = CompOpFlags.kSa;
  const int kNone = CompOpFlags.kNone;
  const int kNop = CompOpFlags.kNop;
  const int kNopIfDaEq0 = CompOpFlags.kNopIfDaEq0;
  const int kNopIfDaEq1 = CompOpFlags.kNopIfDaEq1;
  const int kNopIfSaEq0 = CompOpFlags.kNopIfSaEq0;
  const int kNopIfSaEq1 = CompOpFlags.kNopIfSaEq1;

  return op == CompOpExt.kSrcOver
      ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
      : op == CompOpExt.kSrcCopy
          ? kTypeB | kNone | kNone | kSc | kSa | kNone | kNone
          : op == CompOpExt.kSrcIn
              ? kTypeB | kNone | kDa | kSc | kSa | kNopIfDaEq0 | kNone
              : op == CompOpExt.kSrcOut
                  ? kTypeB | kNone | kDa | kSc | kSa | kNone | kNone
                  : op == CompOpExt.kSrcAtop
                      ? kTypeA |
                          kDc |
                          kDa |
                          kSc |
                          kSa |
                          kNopIfDaEq0 |
                          kNopIfSaEq0
                      : op == CompOpExt.kDstOver
                          ? kTypeA |
                              kDc |
                              kDa |
                              kSc |
                              kSa |
                              kNopIfDaEq1 |
                              kNopIfSaEq0
                          : op == CompOpExt.kDstCopy
                              ? kTypeC | kDc | kDa | kNone | kNone | kNop | kNop
                              : op == CompOpExt.kDstIn
                                  ? kTypeB |
                                      kDc |
                                      kDa |
                                      kNone |
                                      kSa |
                                      kNone |
                                      kNopIfSaEq1
                                  : op == CompOpExt.kDstOut
                                      ? kTypeA |
                                          kDc |
                                          kDa |
                                          kNone |
                                          kSa |
                                          kNone |
                                          kNopIfSaEq0
                                      : op == CompOpExt.kDstAtop
                                          ? kTypeB |
                                              kDc |
                                              kDa |
                                              kSc |
                                              kSa |
                                              kNone |
                                              kNone
                                          : op == CompOpExt.kXor
                                              ? kTypeA |
                                                  kDc |
                                                  kDa |
                                                  kSc |
                                                  kSa |
                                                  kNone |
                                                  kNopIfSaEq0
                                              : op == CompOpExt.kClear
                                                  ? kTypeC |
                                                      kNone |
                                                      kNone |
                                                      kNone |
                                                      kNone |
                                                      kNopIfDaEq0 |
                                                      kNone
                                                  : op == CompOpExt.kPlus
                                                      ? kTypeA |
                                                          kDc |
                                                          kDa |
                                                          kSc |
                                                          kSa |
                                                          kNone |
                                                          kNopIfSaEq0
                                                      : op == CompOpExt.kMinus
                                                          ? kTypeC |
                                                              kDc |
                                                              kDa |
                                                              kSc |
                                                              kSa |
                                                              kNone |
                                                              kNopIfSaEq0
                                                          : op ==
                                                                  CompOpExt
                                                                      .kModulate
                                                              ? kTypeB |
                                                                  kDc |
                                                                  kDa |
                                                                  kSc |
                                                                  kSa |
                                                                  kNopIfDaEq0 |
                                                                  kNone
                                                              : op ==
                                                                      CompOpExt
                                                                          .kMultiply
                                                                  ? kTypeA |
                                                                      kDc |
                                                                      kDa |
                                                                      kSc |
                                                                      kSa |
                                                                      kNopIfDaEq0 |
                                                                      kNopIfSaEq0
                                                                  : op ==
                                                                          CompOpExt
                                                                              .kScreen
                                                                      ? kTypeA |
                                                                          kDc |
                                                                          kDa |
                                                                          kSc |
                                                                          kSa |
                                                                          kNone |
                                                                          kNopIfSaEq0
                                                                      : op ==
                                                                              CompOpExt
                                                                                  .kOverlay
                                                                          ? kTypeA |
                                                                              kDc |
                                                                              kDa |
                                                                              kSc |
                                                                              kSa |
                                                                              kNone |
                                                                              kNopIfSaEq0
                                                                          : op == CompOpExt.kDarken
                                                                              ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                              : op == CompOpExt.kLighten
                                                                                  ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                  : op == CompOpExt.kColorDodge
                                                                                      ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                      : op == CompOpExt.kColorBurn
                                                                                          ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                          : op == CompOpExt.kLinearBurn
                                                                                              ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                              : op == CompOpExt.kLinearLight
                                                                                                  ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                                  : op == CompOpExt.kPinLight
                                                                                                      ? kTypeC | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                                      : op == CompOpExt.kHardLight
                                                                                                          ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                                          : op == CompOpExt.kSoftLight
                                                                                                              ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                                              : op == CompOpExt.kDifference
                                                                                                                  ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                                                  : op == CompOpExt.kExclusion
                                                                                                                      ? kTypeA | kDc | kDa | kSc | kSa | kNone | kNopIfSaEq0
                                                                                                                      : op == CompOpExt.kAlphaInv
                                                                                                                          ? kTypeC | kNone | kDa | kNone | kNone | kNone | kNone
                                                                                                                          : kNone;
}

/// `bl::comp_op_info_table` (`kCompOpExtCount` entries of [CompOpInfo]
/// flags).
final Uint16List compOpInfoTable = Uint16List.fromList(
    List<int>.generate(kCompOpExtCount, _compOpInfoGen, growable: false));

/// `bl::CompOpSimplifyInfo` - simplification of a composition operator
/// (pipeline signature bits in the low 16 bits, [CompOpSolidId] above).
extension type const CompOpSimplifyInfo(int data) {
  static const int kCompOpShift = 8; // bit_shift_of(kMaskCompOp)
  static const int kDstFmtShift = 0; // bit_shift_of(kMaskDstFormat)
  static const int kSrcFmtShift = 4; // bit_shift_of(kMaskSrcFormat)
  static const int kSolidIdShift = 16;

  /// `signature_bits()` (the pipeline `Signature` value).
  int get signatureBits => data & 0xFFFF;

  /// `comp_op()` ([CompOpExt]).
  int get compOp => (data & PipelineSignatureMasks.kMaskCompOp) >> kCompOpShift;

  /// `dst_format()` ([FormatExt]).
  int get dstFormat =>
      (data & PipelineSignatureMasks.kMaskDstFormat) >> kDstFmtShift;

  /// `src_format()` ([FormatExt]).
  int get srcFormat =>
      (data & PipelineSignatureMasks.kMaskSrcFormat) >> kSrcFmtShift;

  /// `solid_id()` ([CompOpSolidId]).
  int get solidId => data >> kSolidIdShift;

  /// `make()`.
  static CompOpSimplifyInfo make(int compOp, int d, int s, int solidId) =>
      CompOpSimplifyInfo((compOp << kCompOpShift) |
          (d << kDstFmtShift) |
          (s << kSrcFmtShift) |
          (solidId << kSolidIdShift));

  /// `dst_copy()`.
  static CompOpSimplifyInfo dstCopy() => make(CompOpExt.kDstCopy,
      FormatExt.kNone, FormatExt.kNone, CompOpSolidId.kAlwaysNop);
}

/// `bl::kCompOpSimplifyRecordSize`.
const int kCompOpSimplifyRecordSize =
    kCompOpExtCount * (FormatExt.kMaxReserved + 1);

/// `bl::CompOpSimplifyInfoTable` - one record set (indexed by
/// `comp_op * kFormatExtCount + src_format`) per destination [BLFormat].
final class CompOpSimplifyInfoTable {
  final List<Uint32List> data;

  CompOpSimplifyInfoTable._(this.data);
}

/// `bl::comp_op_simplify_info_table` (built at first use with
/// `CompOpSimplifyInfoRecordSetGen<Dst>`).
final CompOpSimplifyInfoTable compOpSimplifyInfoTable =
    CompOpSimplifyInfoTable._(List<Uint32List>.generate(
        BLFormat.kMaxValue + 1,
        (int dst) => Uint32List.fromList(List<int>.generate(
            kCompOpSimplifyRecordSize,
            (int index) => CompOpSimplifyInfoImpl.simplify(
                    index ~/ kFormatExtCount, dst, index % kFormatExtCount)
                .data,
            growable: false)),
        growable: false));

/// `comp_op_simplify_info_array_of()`: the record set of [dstFormat] and the
/// index of the first entry of [compOp] in it.
({Uint32List records, int index}) compOpSimplifyInfoArrayOf(
        int compOp, int dstFormat) =>
    (
      records: compOpSimplifyInfoTable.data[dstFormat],
      index: compOp * kFormatExtCount
    );

/// `comp_op_simplify_info()`.
CompOpSimplifyInfo compOpSimplifyInfo(
        int compOp, int dstFormat, int srcFormat) =>
    CompOpSimplifyInfo(compOpSimplifyInfoTable.data[dstFormat]
        [compOp * kFormatExtCount + srcFormat]);

/// `bl::CompOpSimplifyInfoImpl` (compopsimplifyimpl_p.h).
abstract final class CompOpSimplifyInfoImpl {
  // Shorthands of pixel formats.

  static CompOpSimplifyInfo makeOp(int compOp, int d, int s) {
    return CompOpSimplifyInfo.make(compOp, d, s, CompOpSolidId.kNone);
  }

  static CompOpSimplifyInfo transparent(int compOp, int d, int s) {
    return CompOpSimplifyInfo.make(compOp, d, s, CompOpSolidId.kTransparent);
  }

  static CompOpSimplifyInfo opaqueBlack(int compOp, int d, int s) {
    return CompOpSimplifyInfo.make(compOp, d, s, CompOpSolidId.kOpaqueBlack);
  }

  static CompOpSimplifyInfo opaqueWhite(int compOp, int d, int s) {
    return CompOpSimplifyInfo.make(compOp, d, s, CompOpSolidId.kOpaqueWhite);
  }

  static CompOpSimplifyInfo opaqueAlpha(int compOp, int d, int s) {
    return CompOpSimplifyInfo.make(compOp, d, s, CompOpSolidId.kOpaqueWhite);
  }

  // Internal Formats:
  static CompOpSimplifyInfo alphaInv(int d, int s) {
    return CompOpSimplifyInfo.make(
        CompOpExt.kAlphaInv, d, s, CompOpSolidId.kOpaqueWhite);
  }

  // Clear
  // -----
  //
  // [Clear PRGBxPRGB]
  //   Dca' = 0                              Dca' = Dca.(1 - m)
  //   Da'  = 0                              Da'  = Da .(1 - m)
  //
  // [Clear XRGBxPRGB]
  //   Dc'  = 0                              Dc'  = Dca.(1 - m)
  //
  // [Clear PRGBxXRGB] ~= [Clear PRGBxPRGB]
  // [Clear XRGBxXRGB] ~= [Clear XRGBxPRGB]
  static CompOpSimplifyInfo clear(int d, int s) {
    return d == FormatExt.kPRGB32
        ? transparent(CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kPRGB32)
        : d == FormatExt.kXRGB32
            ? opaqueBlack(
                CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kA8
                ? transparent(
                    CompOpExt.kSrcCopy, FormatExt.kA8, FormatExt.kPRGB32)
                : makeOp(CompOpExt.kClear, d, s);
  }

  // SrcCopy
  // -------
  //
  // [Src PRGBxPRGB]
  //   Dca' = Sca                            Dca' = Sca.m + Dca.(1 - m)
  //   Da'  = Sa                             Da'  = Sa .m + Da .(1 - m)
  //
  // [Src PRGBxXRGB] ~= [Src PRGBxPRGB]
  //   Dca' = Sc                             Dca' = Sc.m + Dca.(1 - m)
  //   Da'  = 1                              Da'  = 1 .m + Da .(1 - m)
  //
  // [Src XRGBxPRGB]
  //   Dc'  = Sca                            Dc'  = Sca.m + Dc.(1 - m)
  //
  // [Src XRGBxXRGB]
  //   Dc'  = Sc                             Dc'  = Sc.m + Dc.(1 - m)
  static CompOpSimplifyInfo srcCopy(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? makeOp(CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kPRGB32)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? makeOp(CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                ? makeOp(
                    CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kXRGB32)
                : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                    ? makeOp(CompOpExt.kSrcCopy, FormatExt.kPRGB32,
                        FormatExt.kXRGB32)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                        ? makeOp(CompOpExt.kSrcCopy, FormatExt.kPRGB32,
                            FormatExt.kXRGB32)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                            ? makeOp(CompOpExt.kSrcCopy, FormatExt.kPRGB32,
                                FormatExt.kPRGB32)
                            : d == FormatExt.kA8 && s == FormatExt.kZERO32
                                ? clear(FormatExt.kA8, FormatExt.kZERO32)
                                : d == FormatExt.kA8 && s == FormatExt.kXRGB32
                                    ? opaqueAlpha(CompOpExt.kSrcCopy, d,
                                        FormatExt.kPRGB32)
                                    : d == FormatExt.kA8 &&
                                            s == FormatExt.kFRGB32
                                        ? opaqueAlpha(CompOpExt.kSrcCopy, d,
                                            FormatExt.kPRGB32)
                                        : makeOp(CompOpExt.kSrcCopy, d, s);
  }

  // DstCopy
  // -------
  //
  // [DstCopy ANYxANY]
  //   Dca' = Dca
  //   Da   = Da
  static CompOpSimplifyInfo dstCopy(int d, int s) {
    return CompOpSimplifyInfo.dstCopy();
  }

  // SrcOver
  // -------
  //
  // [SrcOver PRGBxPRGB]
  //   Dca' = Sca + Dca.(1 - Sa)             Dca' = Sca.m + Dca.(1 - Sa.m)
  //   Da'  = Sa  + Da .(1 - Sa)             Da'  = Sa .m + Da .(1 - Sa.m)
  //
  // [SrcOver PRGBxXRGB] ~= [Src PRGBxPRGB]
  //   Dca' = Sc                             Dca' = Sc.m + Dca.(1 - m)
  //   Da'  = 1                              Da'  = 1 .m + Da .(1 - m)
  //
  // [SrcOver XRGBxPRGB] ~= [SrcOver PRGBxPRGB]
  //   Dc'  = Sca   + Dc.(1 - Sa  )          Dc'  = Sca.m + Dc.(1 - Sa.m)
  //
  // [SrcOver XRGBxXRGB] ~= [Src PRGBxPRGB]
  //   Dc'  = Sc                             Dc'  = Sc.m + Dc.(1 - m)
  static CompOpSimplifyInfo srcOver(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(FormatExt.kPRGB32, FormatExt.kPRGB32)
        : d == FormatExt.kPRGB32 && s == FormatExt.kXRGB32
            ? srcCopy(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
                ? srcCopy(FormatExt.kPRGB32, FormatExt.kFRGB32)
                : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                    ? srcOver(FormatExt.kPRGB32, FormatExt.kPRGB32)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                        ? dstCopy(FormatExt.kPRGB32, FormatExt.kPRGB32)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? srcCopy(FormatExt.kPRGB32, FormatExt.kXRGB32)
                            : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                                ? srcCopy(FormatExt.kPRGB32, FormatExt.kFRGB32)
                                : d == FormatExt.kA8 && s == FormatExt.kZERO32
                                    ? dstCopy(FormatExt.kA8, FormatExt.kPRGB32)
                                    : d == FormatExt.kA8 &&
                                            s == FormatExt.kXRGB32
                                        ? srcCopy(
                                            FormatExt.kA8, FormatExt.kXRGB32)
                                        : d == FormatExt.kA8 &&
                                                s == FormatExt.kFRGB32
                                            ? srcCopy(FormatExt.kA8,
                                                FormatExt.kFRGB32)
                                            : makeOp(CompOpExt.kSrcOver, d, s);
  }

  // DstOver
  // -------
  //
  // [DstOver PRGBxPRGB]
  //   Dca' = Dca + Sca.(1 - Da)             Dca' = Dca + Sca.m.(1 - Da)
  //   Da'  = Da  + Sa .(1 - Da)             Da'  = Da  + Sa .m.(1 - Da)
  //
  // [DstOver PRGBxXRGB] ~= [DstOver PRGBxPRGB]
  //   Dca' = Dca + Sc.(1 - Da)              Dca' = Dca + Sc.m.(1 - Da)
  //   Da'  = Da  + 1 .(1 - Da)              Da'  = Da  + 1 .m.(1 - Da)
  //
  // [DstOver XRGBxPRGB] ~= [Dst]
  //   Dc'  = Dc
  //
  // [DstOver XRGBxXRGB] ~= [Dst]
  //   Dc'  = Dc
  static CompOpSimplifyInfo dstOver(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(FormatExt.kPRGB32, FormatExt.kPRGB32)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? dstOver(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32
                ? dstCopy(d, s)
                : d == FormatExt.kA8
                    ? srcOver(d, s)
                    : makeOp(CompOpExt.kDstOver, d, s);
  }

  // SrcIn
  // -----
  //
  // [SrcIn PRGBxPRGB]
  //   Dca' = Sca.Da                         Dca' = Sca.Da.m + Dca.(1 - m)
  //   Da'  = Sa .Da                         Da'  = Sa .Da.m + Da .(1 - m)
  //
  // [SrcIn PRGBxXRGB] ~= [SrcIn PRGBxPRGB]
  //   Dca' = Sc.Da                          Dca' = Sc.Da.m + Dca.(1 - m)
  //   Da'  = 1 .Da                          Da'  = 1 .Da.m + Da .(1 - m)
  //
  // [SrcIn XRGBxPRGB]
  //   Dc'  = Sca                            Dc'  = Sca.m + Dc.(1 - m)
  //
  // [SrcIn XRGBxXRGB] ~= [SrcCopy XRGBxXRGB]
  //   Dc'  = Sc                             Dc'  = Sc.m + Dc.(1 - m)
  static CompOpSimplifyInfo srcIn(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? srcIn(FormatExt.kPRGB32, FormatExt.kPRGB32)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? srcIn(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32
                ? srcCopy(d, s)
                : d == FormatExt.kA8 && s == FormatExt.kZERO32
                    ? clear(d, s)
                    : d == FormatExt.kA8 && s == FormatExt.kXRGB32
                        ? dstCopy(d, s)
                        : d == FormatExt.kA8 && s == FormatExt.kFRGB32
                            ? dstCopy(d, s)
                            : makeOp(CompOpExt.kSrcIn, d, s);
  }

  // DstIn
  // -----
  //
  // [DstIn PRGBxPRGB]
  //   Dca' = Dca.Sa                         Dca' = Dca.Sa.m + Dca.(1 - m)
  //   Da'  = Da .Sa                         Da'  = Da .Sa.m + Da .(1 - m)
  //
  // [DstIn PRGBxXRGB] ~= [Dst]
  //   Dca' = Dca
  //   Da'  = Da
  //
  // [DstIn XRGBxPRGB]
  //   Dc'  = Dc.Sa                          Dc'  = Dc.Sa.m + Dc.(1 - m)
  //
  // [DstIn XRGBxXRGB] ~= [Dst]
  //   Dc'  = Dc
  static CompOpSimplifyInfo dstIn(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? srcCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kXRGB32
            ? dstCopy(d, s)
            : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                    ? dstIn(FormatExt.kPRGB32, FormatExt.kPRGB32)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                        ? dstIn(FormatExt.kPRGB32, FormatExt.kFRGB32)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? dstCopy(d, s)
                            : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                                ? dstCopy(d, s)
                                : d == FormatExt.kA8
                                    ? srcIn(d, s)
                                    : makeOp(CompOpExt.kDstIn, d, s);
  }

  // SrcOut
  // ------
  //
  // [SrcOut PRGBxPRGB]
  //   Dca' = Sca.(1 - Da)                   Dca' = Sca.m.(1 - Da) + Dca.(1 - m)
  //   Da'  = Sa .(1 - Da)                   Da'  = Sa .m.(1 - Da) + Da .(1 - m)
  //
  // [SrcOut PRGBxXRGB] ~= [SrcOut PRGBxPRGB]
  //   Dca' = Sc.(1 - Da)                    Dca' = Sc.m.(1 - Da) + Dca.(1 - m)
  //   Da'  = 1 .(1 - Da)                    Da'  = 1 .m.(1 - Da) + Da .(1 - m)
  //
  // [SrcOut XRGBxPRGB] ~= [Clear XRGBxPRGB]
  //   Dc'  = 0                              Dc'  = Dc.(1 - m)
  //
  // [SrcOut XRGBxXRGB] ~= [Clear XRGBxPRGB]
  //   Dc'  = 0                              Dc'  = Dc.(1 - m)
  static CompOpSimplifyInfo srcOut(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? clear(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? srcOut(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32
                ? clear(d, s)
                : d == FormatExt.kA8 && s == FormatExt.kZERO32
                    ? clear(d, s)
                    : d == FormatExt.kA8 && s == FormatExt.kXRGB32
                        ? alphaInv(d, FormatExt.kXRGB32)
                        : d == FormatExt.kA8 && s == FormatExt.kFRGB32
                            ? alphaInv(d, FormatExt.kXRGB32)
                            : makeOp(CompOpExt.kSrcOut, d, s);
  }

  // DstOut
  // ------
  //
  // [DstOut PRGBxPRGB]
  //   Dca' = Dca.(1 - Sa)                   Dca' = Dca.(1 - Sa.m)
  //   Da'  = Da .(1 - Sa)                   Da'  = Da .(1 - Sa.m)
  //
  // [DstOut PRGBxXRGB] ~= [Clear PRGBxPRGB]
  //   Dca' = 0
  //   Da'  = 0
  //
  // [DstOut XRGBxPRGB]
  //   Dc'  = Dc.(1 - Sa)                    Dc'  = Dc.(1 - Sa.m)
  //
  // [DstOut XRGBxXRGB] ~= [Clear XRGBxPRGB]
  //   Dc'  = 0
  static CompOpSimplifyInfo dstOut(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kXRGB32
            ? clear(d, s)
            : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
                ? clear(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                    ? dstCopy(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                        ? clear(d, s)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                            ? clear(d, s)
                            : d == FormatExt.kA8 && s == FormatExt.kZERO32
                                ? dstCopy(d, s)
                                : d == FormatExt.kA8 && s == FormatExt.kXRGB32
                                    ? clear(d, s)
                                    : d == FormatExt.kA8 &&
                                            s == FormatExt.kFRGB32
                                        ? clear(d, s)
                                        : makeOp(CompOpExt.kDstOut, d, s);
  }

  // SrcAtop
  // -------
  //
  // [SrcAtop PRGBxPRGB]
  //   Dca' = Sca.Da + Dca.(1 - Sa)          Dca' = Sca.Da.m + Dca.(1 - Sa.m)
  //   Da'  = Sa .Da + Da .(1 - Sa) = Da     Da'  = Sa .Da.m + Da .(1 - Sa.m) = Da
  //
  // [SrcAtop PRGBxXRGB] ~= [SrcIn PRGBxPRGB]
  //   Dca' = Sc.Da                          Dca' = Sc.Da.m + Dca.(1 - m)
  //   Da'  = 1 .Da                          Da'  = 1 .Da.m + Da .(1 - m)
  //
  // [SrcAtop XRGBxPRGB] ~= [SrcOver PRGBxPRGB]
  //   Dc'  = Sca + Dc.(1 - Sa)              Dc'  = Sca.m + Dc.(1 - Sa.m)
  //
  // [SrcAtop XRGBxXRGB] ~= [Src PRGBxPRGB]
  //   Dc'  = Sc                             Dc'  = Sc.m + Dc.(1 - m)
  static CompOpSimplifyInfo srcAtop(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kXRGB32
            ? srcIn(d, s)
            : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
                ? srcIn(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                    ? srcOver(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                        ? srcOver(d, s)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? srcCopy(d, s)
                            : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                                ? srcCopy(d, s)
                                : d == FormatExt.kA8
                                    ? dstCopy(d, s)
                                    : makeOp(CompOpExt.kSrcAtop, d, s);
  }

  // DstAtop
  // -------
  //
  // [DstAtop PRGBxPRGB]
  //   Dca' = Dca.Sa + Sca.(1 - Da)          Dca' = Dca.(1 - m.(1 - Sa)) + Sca.m.(1 - Da)
  //   Da'  = Da .Sa + Sa .(1 - Da) = Sa     Da'  = Da .(1 - m.(1 - Sa)) + Sa .m.(1 - Da)
  //
  // [DstAtop PRGBxXRGB] ~= [DstOver PRGBxPRGB]
  //   Dca' = Dca + Sc.(1 - Da)              Dca' = Dca + Sc.m.(1 - Da)
  //   Da'  = Da  + 1 .(1 - Da) = 1          Da'  = Da  + 1 .m.(1 - Da)
  //
  // [DstAtop XRGBxPRGB] ~= [DstIn XRGBxPRGB]
  //   Dc'  = Dc.Sa                          Dc'  = Dc.(1 - m.(1 - Sa)) = Dc.(1 - m) + Dc.Sa.m
  //
  // [DstAtop XRGBxXRGB] ~= [Dst]
  //   Dc'  = Dc
  static CompOpSimplifyInfo dstAtop(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? clear(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kXRGB32
            ? dstOver(d, s)
            : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
                ? dstOver(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                    ? dstIn(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                        ? clear(d, s)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? dstCopy(d, s)
                            : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                                ? dstCopy(d, s)
                                : d == FormatExt.kA8
                                    ? srcCopy(d, s)
                                    : makeOp(CompOpExt.kDstAtop, d, s);
  }

  // Xor
  // ---
  //
  // [Xor PRGBxPRGB]
  //   Dca' = Dca.(1 - Sa) + Sca.(1 - Da)    Dca' = Dca.(1 - Sa.m) + Sca.m.(1 - Da)
  //   Da'  = Da .(1 - Sa) + Sa .(1 - Da)    Da'  = Da .(1 - Sa.m) + Sa .m.(1 - Da)
  //
  // [Xor PRGBxXRGB] ~= [SrcOut PRGBxPRGB]
  //   Dca' = Sca.(1 - Da)                   Dca' = Sca.m.(1 - Da) + Dca.(1 - m)
  //   Da'  = 1  .(1 - Da)                   Da'  = 1  .m.(1 - Da) + Da .(1 - m)
  //
  // [Xor XRGBxPRGB] ~= [DstOut XRGBxPRGB]
  //   Dc'  = Dc.(1 - Sa)                    Dc'  = Dc.(1 - Sa.m)
  //
  // [Xor XRGBxXRGB] ~= [Clear XRGBxPRGB]
  //   Dc'  = 0                              Dc'  = Dc.(1 - m)
  static CompOpSimplifyInfo xor(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kXRGB32
            ? srcOut(d, s)
            : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
                ? srcOut(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                    ? dstOut(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                        ? dstCopy(d, s)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? clear(d, s)
                            : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                                ? clear(d, s)
                                : d == FormatExt.kA8 && s == FormatExt.kZERO32
                                    ? dstCopy(d, s)
                                    : d == FormatExt.kA8 &&
                                            s == FormatExt.kXRGB32
                                        ? alphaInv(d, FormatExt.kXRGB32)
                                        : d == FormatExt.kA8 &&
                                                s == FormatExt.kFRGB32
                                            ? alphaInv(d, FormatExt.kXRGB32)
                                            : makeOp(CompOpExt.kXor, d, s);
  }

  // Plus
  // ----
  //
  // [Plus PRGBxPRGB]
  //   Dca' = Clamp(Dca + Sca)               Dca' = Clamp(Dca + Sca.m)
  //   Da'  = Clamp(Da  + Sa )               Da'  = Clamp(Da  + Sa .m)
  //
  // [Plus PRGBxXRGB] ~= [Plus PRGBxPRGB]
  //   Dca' = Clamp(Dca + Sc)                Dca' = Clamp(Dca + Sc.m)
  //   Da'  = Clamp(Da  + 1 )                Da'  = Clamp(Da  + 1 .m)
  //
  // [Plus XRGBxPRGB] ~= [Plus PRGBxPRGB]
  //   Dc'  = Clamp(Dc + Sca)                Dc'  = Clamp(Dc + Sca.m)
  //
  // [Plus XRGBxXRGB] ~= [Plus PRGBxPRGB]
  //   Dc'  = Clamp(Dc + Sc)                 Dc'  = Clamp(Dc + Sc.m)
  static CompOpSimplifyInfo plus(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? plus(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                ? plus(FormatExt.kPRGB32, FormatExt.kPRGB32)
                : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                    ? dstCopy(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                        ? plus(FormatExt.kPRGB32, FormatExt.kPRGB32)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                            ? plus(FormatExt.kPRGB32, FormatExt.kPRGB32)
                            : d == FormatExt.kA8 && s == FormatExt.kZERO32
                                ? dstCopy(d, s)
                                : d == FormatExt.kA8 && s == FormatExt.kXRGB32
                                    ? opaqueAlpha(
                                        CompOpExt.kPlus, d, FormatExt.kPRGB32)
                                    : d == FormatExt.kA8 &&
                                            s == FormatExt.kFRGB32
                                        ? opaqueAlpha(CompOpExt.kPlus, d,
                                            FormatExt.kPRGB32)
                                        : makeOp(CompOpExt.kPlus, d, s);
  }

  // Minus
  // -----
  //
  // [Minus PRGBxPRGB]
  //   Dca' = Clamp(Dca - Sca)               Dca' = Clamp(Dca - Sca).m + Dca.(1 - m)
  //   Da'  = Da + Sa.(1 - Da)               Da'  = Da + Sa.m(1 - Da)
  //
  // [Minus PRGBxXRGB] ~= [Minus PRGBxPRGB]
  //   Dca' = Clamp(Dca - Sc)                Dca' = Clamp(Dca - Sc).m + Dca.(1 - m)
  //   Da'  = Da + 1.(1 - Da) = 1            Da'  = Da + 1.m(1 - Da)
  //
  // [Minus XRGBxPRGB]
  //   Dc'  = Clamp(Dc - Sca)                Dc'  = Clamp(Dc - Sca).m + Dc.(1 - m)
  //
  // [Minus XRGBxXRGB] ~= [Minus XRGBxPRGB]
  //   Dc'  = Clamp(Dc - Sc)                 Dc'  = Clamp(Dc - Sc).m + Dc.(1 - m)
  //
  // NOTE:
  //   `Clamp(a - b)` == `Max(a - b, 0)` == `1 - Min(1 - a + b, 1)`
  static CompOpSimplifyInfo minus(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? minus(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                ? minus(FormatExt.kPRGB32, FormatExt.kPRGB32)
                : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                    ? dstCopy(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                        ? minus(FormatExt.kPRGB32, FormatExt.kPRGB32)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? minus(FormatExt.kPRGB32, FormatExt.kPRGB32)
                            : d == FormatExt.kA8
                                ? srcOver(d, s)
                                : makeOp(CompOpExt.kMinus, d, s);
  }

  // Modulate
  // --------
  //
  // [Modulate PRGBxPRGB]
  //   Dca' = Dca.Sca
  //   Da'  = Da .Sa
  //
  //   Dca' = Dca.(Sca.m + 1 - m)
  //   Da'  = Da .(Sa .m + 1 - m)
  //
  // [Modulate PRGBxXRGB]
  //   Dca' = Dca.Sc
  //   Da'  = Da .1
  //
  //   Dca' = Dca.(Sc.m + 1 - m)
  //   Da'  = Da .(1 .m + 1 - m) = Da
  //
  // [Modulate XRGBxPRGB]
  //   Dc' = Dc.Sca
  //   Dc' = Dc.(Sca.m + 1 - m)
  //
  // [Modulate XRGBxXRGB]
  //   Dc' = Dc.Sc
  //   Dc' = Dc.(Sc.m + 1 - m)
  static CompOpSimplifyInfo modulate(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? transparent(CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kPRGB32)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? modulate(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? opaqueBlack(
                    CompOpExt.kSrcCopy, FormatExt.kPRGB32, FormatExt.kPRGB32)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? modulate(FormatExt.kXRGB32, FormatExt.kPRGB32)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                        ? modulate(FormatExt.kXRGB32, FormatExt.kPRGB32)
                        : d == FormatExt.kA8 || s == FormatExt.kA8
                            ? dstIn(d, s)
                            : makeOp(CompOpExt.kModulate, d, s);
  }

  // Multiply
  // --------
  //
  // [Multiply PRGBxPRGB]
  //   Dca' = Dca.(Sca + 1 - Sa) + Sca.(1 - Da)
  //   Da'  = Da .(Sa  + 1 - Sa) + Sa .(1 - Da) = Da + Sa.(1 - Da)
  //
  //   Dca' = Dca.(Sca.m + 1 - Sa.m) + Sca.m(1 - Da)
  //   Da'  = Da .(Sa .m + 1 - Sa.m) + Sa .m(1 - Da) = Da + Sa.m(1 - Da)
  //
  // [Multiply PRGBxXRGB]
  //   Dca' = Sc.(Dca + 1 - Da)
  //   Da'  = 1 .(Da  + 1 - Da) = 1
  //
  //   Dca' = Dca.(Sc.m + 1 - 1.m) + Sc.m(1 - Da)
  //   Da'  = Da .(1 .m + 1 - 1.m) + 1 .m(1 - Da) = Da + Sa.m(1 - Da)
  //
  // [Multiply XRGBxPRGB] ~= [Modulate XRGBxPRGB]
  //   Dc'  = Dc.(Sca   + 1 - Sa  )
  //   Dc'  = Dc.(Sca.m + 1 - Sa.m)
  //
  // [Multiply XRGBxXRGB] ~= [Modulate XRGBxXRGB]
  //   Dc'  = Dc.Sc
  //   Dc'  = Dc.(Sc.m + 1 - m)
  static CompOpSimplifyInfo multiply(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? multiply(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? modulate(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                        ? modulate(FormatExt.kXRGB32, FormatExt.kXRGB32)
                        : d == FormatExt.kA8 || s == FormatExt.kA8
                            ? dstOver(d, s)
                            : makeOp(CompOpExt.kMultiply, d, s);
  }

  // Screen
  // ------
  //
  // [Screen PRGBxPRGB]
  //   Dca' = Dca + Sca.(1 - Dca)
  //   Da'  = Da  + Sa .(1 - Da )
  //
  //   Dca' = Dca + Sca.m.(1 - Dca)
  //   Da'  = Da  + Sa .m.(1 - Da )
  //
  // [Screen PRGBxXRGB] ~= [Screen PRGBxPRGB]
  //   Dca' = Dca + Sc.(1 - Dca)
  //   Da'  = Da  + 1 .(1 - Da )
  //
  //   Dca' = Dca + Sc.m.(1 - Dca)
  //   Da'  = Da  + 1 .m.(1 - Da )
  //
  // [Screen XRGBxPRGB] ~= [Screen PRGBxPRGB]
  //   Dc'  = Dc + Sca  .(1 - Dca)
  //   Dc'  = Dc + Sca.m.(1 - Dca)
  //
  // [Screen PRGBxPRGB] ~= [Screen PRGBxPRGB]
  //   Dc'  = Dc + Sc  .(1 - Dc)
  //   Dc'  = Dc + Sc.m.(1 - Dc)

  static CompOpSimplifyInfo screen(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? screen(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kPRGB32
                ? screen(FormatExt.kPRGB32, FormatExt.kPRGB32)
                : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                    ? dstCopy(d, s)
                    : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                        ? screen(FormatExt.kPRGB32, FormatExt.kPRGB32)
                        : d == FormatExt.kXRGB32 && s == FormatExt.kXRGB32
                            ? screen(FormatExt.kPRGB32, FormatExt.kXRGB32)
                            : d == FormatExt.kA8 || s == FormatExt.kA8
                                ? srcOver(d, s)
                                : makeOp(CompOpExt.kScreen, d, s);
  }

  // Overlay
  // -------
  //
  // [Overlay PRGBxPRGB]
  //   if (2.Dca < Da)
  //     Dca' = Dca + Sca - (Dca.Sa + Sca.Da - 2.Sca.Dca)
  //     Da'  = Da  + Sa  - Sa.Da
  //   else
  //     Dca' = Dca + Sca + (Dca.Sa + Sca.Da - 2.Sca.Dca) - Sa.Da
  //     Da'  = Da  + Sa  - Sa.Da
  //
  // [Overlay PRGBxXRGB]
  //   if (2.Dca < Da)
  //     Dca' = Sc.(2.Dca - Da + 1)
  //     Da'  = 1
  //   else
  //     Dca' = 2.Dca - Da - Sc.(1 - (2.Dca - Da))
  //     Da'  = 1
  //
  // [Overlay XRGBxPRGB]
  //   if (2.Dca < Da)
  //     Dc'  = Dc - (Dc.Sa - 2.Sca.Dc)
  //   else
  //     Dc'  = Dc + 2.Sca - Sa + (Dca.Sa - 2.Sca.Dc)
  //
  // [Overlay XRGBxXRGB]
  //   if (2.Dc < 1)
  //     Dc'  = 2.Dc.Sc
  //   else
  //     Dc'  = 2.(Dc + Sc) - 2.Sc.Dc - 1
  static CompOpSimplifyInfo overlay(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? overlay(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? overlay(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kOverlay, d, s);
  }

  // Darken
  // ------
  //
  // [Darken PRGBxPRGB]
  //   Dca' = min(Sca.Da, Dca.Sa) + Sca.(1 - Da) + Dca.(1 - Sa)
  //   Da'  = min(Sa .Da, Da .Sa) + Sa .(1 - Da) + Da .(1 - Sa)
  //        = Sa + Da - Sa.Da
  //
  //   Dca' = min(Sca.m.Da, Dca.Sa.m) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //   Da'  = min(Sa .m.Da, Da .Sa.m) + Sa .m.(1 - Da) + Da .(1 - Sa.m)
  //        = Sa.m + Da - Sa.m.Da
  //
  // [Darken PRGBxXRGB]
  //   Dca' = min(Sc.Da, Dca) + Sc.(1 - Da)
  //   Da'  = min(1 .Da, Da ) + 1 .(1 - Da)
  //        = Sa + Da - Sa.Da
  //
  //   Dca' = min(Sc.m.Da, Dca.m) + Sc.m.(1 - Da) + Dca.(1 - 1.m)
  //   Da'  = min(1 .m.Da, Da .m) + 1 .m.(1 - Da) + Da .(1 - 1.m)
  //        = 1.m + Da - 1.m.Da
  //
  // [Darken XRGBxPRGB]
  //   Dc'  = min(Sca  , Dc.Sa  ) + Dc.(1 - Sa  )
  //   Dc'  = min(Sca.m, Dc.Sa.m) + Dc.(1 - Sa.m)
  //
  // [Darken XRGBxXRGB]
  //   Dc'  = min(Sc, Dc)
  //   Dc'  = min(Sc, Dc).m + Dc.(1 - m)
  static CompOpSimplifyInfo darken(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? darken(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? darken(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? dstOver(d, s)
                        : makeOp(CompOpExt.kDarken, d, s);
  }

  // Lighten
  // -------
  //
  // [Lighten PRGBxPRGB]
  //   Dca' = max(Sca.Da, Dca.Sa) + Sca.(1 - Da) + Dca.(1 - Sa)
  //   Da'  = max(Sa .Da, Da .Sa) + Sa .(1 - Da) + Da .(1 - Sa)
  //        = Sa + Da - Sa.Da
  //
  //   Dca' = max(Sca.m.Da, Dca.Sa.m) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //   Da'  = max(Sa .m.Da, Da .Sa.m) + Sa .m.(1 - Da) + Da .(1 - Sa.m)
  //        = Sa.m + Da - Sa.m.Da
  //
  // [Lighten PRGBxXRGB]
  //   Dca' = max(Sc.Da, Dca) + Sc.(1 - Da)
  //   Da'  = max(1 .Da, Da ) + 1 .(1 - Da)
  //        = Sa + Da - Sa.Da
  //
  //   Dca' = max(Sc.m.Da, Dca.m) + Sc.m.(1 - Da) + Dca.(1 - 1.m)
  //   Da'  = max(1 .m.Da, Da .m) + 1 .m.(1 - Da) + Da .(1 - 1.m)
  //        = 1.m + Da - 1.m.Da
  //
  // [Lighten XRGBxPRGB]
  //   Dc'  = max(Sca  , Dc.Sa  ) + Dc.(1 - Sa  )
  //   Dc'  = max(Sca.m, Dc.Sa.m) + Dc.(1 - Sa.m)
  //
  // [Lighten XRGBxXRGB]
  //   Dc'  = max(Sc, Dc)
  //   Dc'  = max(Sc, Dc).m + Dc.(1 - m)
  static CompOpSimplifyInfo lighten(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? lighten(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? lighten(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kLighten, d, s);
  }

  // ColorDodge
  // ----------
  //
  // [ColorDodge PRGBxPRGB]
  //   Dca' = min(Dca.Sa.Sa / max(Sa - Sca, 0.001), Da.Sa) + Sca.(1 - Da) + Dca.(1 - Sa)
  //   Da'  = Sa + Da - Sa.Da
  //
  //   Dca' = min(Dca.Sa.m.Sa.m / max(Sa.m - Sca.m, 0.001), Da.Sa.m) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //   Da'  = Sa.m + Da - Sa.m.Da
  //
  // [ColorDodge PRGBxXRGB]
  //   Dca' = min(Dca / max(1 - Sc, 0.001), Da) + Sc.(1 - Da)
  //   Da'  = 1
  //
  //   Dca' = min(Dca.1.m.1.m / max(1.m - Sc.m, 0.001), Da.1.m) + Sc.m.(1 - Da) + Dca.(1 - 1.m)
  //   Da'  = 1.m + Da - 1.m.Da
  //
  // [ColorDodge XRGBxPRGB]
  //   Dc'  = min(Dc.Sa  .Sa   / max(Sa   - Sca  , 0.001), Sa)   + Dc.(1 - Sa)
  //   Dc'  = min(Dc.Sa.m.Sa.m / max(Sa.m - Sca.m, 0.001), Sa.m) + Dc.(1 - Sa.m)
  //
  // [ColorDodge XRGBxXRGB]
  //   Dc'  = min(Dc / max(1 - Sc, 0.001), 1)
  //   Dc'  = min(Dc / max(1 - Sc, 0.001), 1).m + Dc.(1 - m)
  static CompOpSimplifyInfo colorDodge(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? colorDodge(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? colorDodge(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kColorDodge, d, s);
  }

  // ColorBurn
  // ---------
  //
  // [ColorBurn PRGBxPRGB]
  //   Dca' = Sa.Da - min(Sa.Da, (Da - Dca).Sa.Sa / max(Sca, 0.001)) + Sca.(1 - Da) + Dca.(1 - Sa)
  //   Da'  = Sa + Da - Sa.Da
  //
  //   Dca' = Sa.m.Da - min(Sa.m.Da, (Da - Dca).Sa.m.Sa.m / max(Sca.m, 0.001)) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //   Da'  = Sa.m + Da - Sa.m.Da
  //
  // [ColorBurn PRGBxXRGB]
  //   Dca' = 1.Da - min(Da, (Da - Dca) / max(Sc, 0.001)) + Sc.(1 - Da)
  //   Da'  = 1
  //
  //   Dca' = m.Da - min(1.m.Da, (Da - Dca).1.m.1.m / max(Sc.m, 0.001)) + Sc.m.(1 - Da) + Dca.(1 - 1.m)
  //   Da'  = 1.m + Da - 1.m.Da
  //
  // [ColorBurn XRGBxPRGB]
  //   Dc'  = Sa   - min(Sa  , (1 - Dc).Sa  .Sa   / max(Sca  , 0.001)) + Dc.(1 - Sa)
  //   Dc'  = Sa.m - min(Sa.m, (1 - Dc).Sa.m.Sa.m / max(Sca.m, 0.001)) + Dc.(1 - Sa.m)
  //
  // [ColorBurn XRGBxXRGB]
  //   Dc'  = (1 - min(1, (1 - Dc) / max(Sc, 0.001)))
  //   Dc'  = (1 - min(1, (1 - Dc) / max(Sc, 0.001))).m + Dc.(1 - m)
  static CompOpSimplifyInfo colorBurn(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? colorBurn(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? colorBurn(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? dstOver(d, s)
                        : makeOp(CompOpExt.kColorBurn, d, s);
  }

  // LinearBurn
  // ----------
  //
  // [LinearBurn PRGBxPRGB]
  //   Dca' = Clamp(Dca + Sca - Sa.Da)
  //   Da'  = Da + Sa - Sa.Da
  //
  //   Dca' = Clamp(Dca + Sca - Sa.Da).m + Dca.(1 - m)
  //   Da'  = Sa.m.(1 - Da) + Da
  //
  // [LinearBurn PRGBxXRGB]
  //   Dca' = Clamp(Dca + Sc - Da)
  //   Da'  = 1
  //
  //   Dca' = Clamp(Dca + Sc - Da).m + Dca.(1 - m)
  //   Da'  = Da + Sa - Sa.Da
  //
  // [LinearBurn XRGBxPRGB]
  //   Dc'  = Clamp(Dc + Sca - Sa)
  //   Dc'  = Clamp(Dc + Sca - Sa).m + Dc.(1 - m)
  //
  // [LinearBurn XRGBxXRGB]
  //   Dc'  = Clamp(Dc + Sc - 1)
  //   Dc'  = Clamp(Dc + Sc - 1).m + Dc.(1 - m)
  static CompOpSimplifyInfo linearBurn(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? linearBurn(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? linearBurn(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? dstOver(d, s)
                        : makeOp(CompOpExt.kLinearBurn, d, s);
  }

  // LinearLight
  // -----------
  //
  // [LinearLight PRGBxPRGB]
  //   Dca' = min(max(Dca.Sa + 2.Sca.Da - Sa.Da, 0), Sa.Da) + Sca.(1 - Da) + Dca.(1 - Sa)
  //   Da'  = Da + Sa - Sa.Da
  //
  //   Dca' = min(max((Dca.Sa.m + 2.Sca.m.Da - Sa.m.Da), 0), Sa.m.Da) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //   Da'  = Da + Sa.m - Sa.m.Da
  //
  // [LinearLight PRGBxXRGB]
  //   Dca' = min(max((Dca + 2.Sc.Da - Da), 0), Da) + Sc.(1 - Da)
  //   Da'  = 1
  //
  //   Dca' = min(max((Dca.1.m + 2.Sc.m.Da - 1.m.Da), 0), 1.m.Da) + Sc.m.(1 - Da) + Dca.(1 - m)
  //   Da'  = Da + Sa.m - Sa.m.Da
  //
  // [LinearLight XRGBxPRGB]
  //   Dca' = min(max((Dc.Sa   + 2.Sca   - Sa  ), 0), Sa  ) + Dca.(1 - Sa)
  //   Dca' = min(max((Dc.Sa.m + 2.Sca.m - Sa.m), 0), Sa.m) + Dca.(1 - Sa.m)
  //
  // [LinearLight XRGBxXRGB]
  //   Dc'  = min(max((Dc + 2.Sc - 1), 0), 1)
  //   Dc'  = min(max((Dc + 2.Sc - 1), 0), 1).m + Dca.(1 - m)
  static CompOpSimplifyInfo linearLight(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? linearLight(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? linearLight(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kLinearLight, d, s);
  }

  // PinLight
  // --------
  //
  // [PinLight PRGBxPRGB]
  //   if 2.Sca <= Sa
  //     Dca' = min(Dca + Sca - Sca.Da, Dca + Sca + Sca.Da - Dca.Sa)
  //     Da'  = min(Da  + Sa  - Sa .Da, Da  + Sa  + Sa .Da - Da .Sa) = Da + Sa.(1 - Da)
  //   else
  //     Dca' = max(Dca + Sca - Sca.Da, Dca + Sca + Sca.Da - Dca.Sa - Da.Sa)
  //     Da'  = max(Da  + Sa  - Sa .Da, Da  + Sa  + Sa .Da - Da .Sa - Da.Sa) = Da + Sa.(1 - Da)
  //
  //   if 2.Sca.m <= Sa.m
  //     Dca' = min(Dca.Sa.m, 2.Sca.m.Da) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //     Da'  = Da + Sa.m.(1 - Da)
  //   else
  //     Dca' = max(Dca.Sa.m, 2.Sca.m.Da - Sa.m.Da) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //     Da'  = Da + Sa.m.(1 - Da)
  //
  // [PinLight PRGBxXRGB]
  //   if 2.Sc <= 1
  //     Dca' = min(Dca, 2.Sc.Da) + Sc.(1 - Da)
  //     Da'  = 1
  //   else
  //     Dca' = max(Dca, 2.Sc.Da - Da) + Sc.(1 - Da)
  //     Da'  = 1
  //
  //   if 2.Sc.m <= 1.m
  //     Dca' = min(Dca.m, 2.Sc.m.Da) + Sc.m.(1 - Da) + Dca.(1 - m)
  //     Da'  = Da + m.(1 - Da)
  //   else
  //     Dca' = max(Dca.m, 2.Sc.m.Da - m.Da) + Sc.m.(1 - Da) + Dc.(1 - m)
  //     Da'  = Da + m.(1 - Da)
  //
  // [PinLight XRGBxPRGB]
  //   if 2.Sca <= Sa
  //     Dc'  = min(Dc.Sa, 2.Sca) + Dc.(1 - Sa)
  //   else
  //     Dc'  = max(Dc.Sa, 2.Sca - Sa) + Dc.(1 - Sa)
  //
  //   if 2.Sca.m <= Sa.m
  //     Dc'  = min(Dc.Sa.m, 2.Sca.m) + Dc.(1 - Sa.m)
  //   else
  //     Dc'  = max(Dc.Sa.m, 2.Sca.m - Sa.m) + Dc.(1 - Sa.m)
  //
  // [PinLight XRGBxXRGB]
  //   if 2.Sc <= 1
  //     Dc'  = min(Dc, 2.Sc)
  //   else
  //     Dc'  = max(Dc, 2.Sc - 1)
  //
  //   if 2.Sca.m <= Sa.m
  //     Dc'  = min(Dc, 2.Sc).m + Dca.(1 - m)
  //   else
  //     Dc'  = max(Dc, 2.Sc - 1).m + Dca.(1 - m)
  static CompOpSimplifyInfo pinLight(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? pinLight(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? pinLight(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kPinLight, d, s);
  }

  // HardLight
  // ---------
  //
  // [HardLight PRGBxPRGB]
  //   if (2.Sca <= Sa)
  //     Dca' = 2.Sca.Dca + Sca.(1 - Da) + Dca.(1 - Sa)
  //     Da'  = Sa + Da - Sa.Da
  //   else
  //     Dca' = Sa.Da - 2.(Da - Dca).(Sa - Sca) + Sca.(1 - Da) + Dca.(1 - Sa)
  //     Da'  = Sa + Da - Sa.Da
  //
  //   if (2.Sca.m <= Sa.m)
  //     Dca' = 2.Sca.m.Dca + Sca.m(1 - Da) + Dca.(1 - Sa.m)
  //     Da'  = Sa.m + Da - Sa.m.Da
  //   else
  //     Dca' = Sa.m.Da - 2.(Da - Dca).(Sa.m - Sca.m) + Sca.m.(1 - Da) + Dca.(1 - Sa.m)
  //     Da'  = Sa.m + Da - Sa.m.Da
  //
  // [HardLight PRGBxXRGB]
  //   if (2.Sc <= 1)
  //     Dca' = 2.Sc.Dca + Sc.(1 - Da)
  //     Da'  = 1
  //   else
  //     Dca' = Da - 2.(Da - Dca).(1 - Sc) + Sc.(1 - Da)
  //     Da'  = 1
  //
  //   if (2.Sc.m <= m)
  //     Dca' = 2.Sc.m.Dca + Sc.m(1 - Da) + Dca.(1 - m)
  //     Da'  = Da + m.(1 - Da)
  //   else
  //     Dca' = 1.m.Da - 2.(Da - Dca).((1 - Sc).m) + Sc.m.(1 - Da) + Dca.(1 - m)
  //     Da'  = Da + m.(1 - Da)
  //
  // [HardLight XRGBxPRGB]
  //   if (2.Sca <= Sa)
  //     Dc'  = 2.Sca.Dc + Dc.(1 - Sa)
  //   else
  //     Dc'  = Sa - 2.(1 - Dc).(Sa - Sca) + Dc.(1 - Sa)
  //
  //   if (2.Sca.m <= Sa.m)
  //     Dc'  = 2.Sca.m.Dc + Dc.(1 - Sa.m)
  //   else
  //     Dc'  = Sa.m - 2.(1 - Dc).(Sa.m - Sca.m) + Dc.(1 - Sa.m)
  //
  // [HardLight XRGBxXRGB]
  //   if (2.Sc <= 1)
  //     Dc'  = 2.Sc.Dc
  //   else
  //     Dc'  = 1 - 2.(1 - Dc).(1 - Sc)
  //
  //   if (2.Sc.m <= 1.m)
  //     Dc'  = 2.Sc.Dc.m + Dc.(1 - m)
  //   else
  //     Dc'  = (1 - 2.(1 - Dc).(1 - Sc)).m - Dc.(1 - m)
  static CompOpSimplifyInfo hardLight(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? hardLight(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? hardLight(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8 || s == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kHardLight, d, s);
  }

  // SoftLight
  // ---------
  //
  // [SoftLight PRGBxPRGB]
  //   Dc = Dca/Da
  //   if 2.Sca - Sa <= 0
  //     Dca' = Dca + Sca.(1 - Da) + (2.Sca - Sa).Da.[[              Dc.(1 - Dc)           ]]
  //     Da'  = Da + Sa - Sa.Da
  //   else if 2.Sca - Sa > 0 and 4.Dc <= 1
  //     Dca' = Dca + Sca.(1 - Da) + (2.Sca - Sa).Da.[[ 4.Dc.(4.Dc.Dc + Dc - 4.Dc + 1) - Dc]]
  //     Da'  = Da + Sa - Sa.Da
  //   else
  //     Dca' = Dca + Sca.(1 - Da) + (2.Sca - Sa).Da.[[             sqrt(Dc) - Dc          ]]
  //     Da'  = Da + Sa - Sa.Da
  //
  // [SoftLight XRGBxXRGB]
  //   if 2.Sc <= 1
  //     Dc' = Dc + (2.Sc - 1).[[              Dc.(1 - Dc)           ]]
  //   else if 2.Sc > 1 and 4.Dc <= 1
  //     Dc' = Dc + (2.Sc - 1).[[ 4.Dc.(4.Dc.Dc + Dc - 4.Dc + 1) - Dc]]
  //   else
  //     Dc' = Dc + (2.Sc - 1).[[             sqrt(Dc) - Dc          ]]
  static CompOpSimplifyInfo softLight(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? softLight(FormatExt.kPRGB32, FormatExt.kXRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? softLight(FormatExt.kXRGB32, FormatExt.kXRGB32)
                    : d == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kSoftLight, d, s);
  }

  // Difference
  // ----------
  //
  // [Difference PRGBxPRGB]
  //   Dca' = Dca + Sca - 2.min(Sca.Da, Dca.Sa)
  //   Da'  = Sa + Da - Sa.Da
  //
  //   Dca' = Dca + Sca.m - 2.min(Sca.m.Da, Dca.Sa.m)
  //   Da'  = Sa.m + Da - Sa.m.Da
  //
  // [Difference PRGBxXRGB]
  //   Dca' = Dca + Sc - 2.min(Sc.Da, Dca)
  //   Da'  = 1
  //
  //   Dca' = Dca + Sc.m - 2.min(Sc.m.Da, Dca)
  //   Da'  = Da + 1.m - m.Da
  //
  // [Difference XRGBxPRGB]
  //   Dc'  = Dc + Sca   - 2.min(Sca  , Dc.Sa)
  //   Dc'  = Dc + Sca.m - 2.min(Sca.m, Dc.Sa.m)
  //
  // [Difference XRGBxXRGB]
  //   Dc'  = Dc + Sc   - 2.min(Sc  , Dc  )
  //   Dc'  = Dc + Sc.m - 2.min(Sc.m, Dc.m)
  static CompOpSimplifyInfo difference(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? difference(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? difference(FormatExt.kXRGB32, FormatExt.kPRGB32)
                    : d == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kDifference, d, s);
  }

  // Exclusion
  // ---------
  //
  // [Exclusion PRGBxPRGB]
  //   Dca' = Dca + Sca.(Da - 2.Dca)
  //   Da'  = Da  + Sa - Sa.Da
  //
  //   Dca' = Dca + Sca.m.(Da - 2.Dca)
  //   Da'  = Da  + Sa.m - Sa.m.Da
  //
  // [Exclusion PRGBxXRGB] ~= [Exclusion PRGBxPRGB]
  //   Dca' = Dca + Sc.(Da - 2.Dca)
  //   Da'  = Da  + 1 - 1.Da
  //
  //   Dca' = Dca + Sc.m.(Da - 2.Dca)
  //   Da'  = Da  + 1.m - 1.m.Da
  //
  // [Exclusion XRGBxPRGB]
  //   Dc'  = Dc + Sca  .(1 - 2.Dc)
  //   Dc'  = Dc + Sca.m.(1 - 2.Dc)
  //
  // [Exclusion XRGBxXRGB] ~= [Exclusion XRGBxPRGB]
  //   Dc'  = Dc + Sc  .(1 - 2.Dc)
  //   Dc'  = Dc + Sc.m.(1 - 2.Dc)
  static CompOpSimplifyInfo exclusion(int d, int s) {
    return d == FormatExt.kPRGB32 && s == FormatExt.kZERO32
        ? dstCopy(d, s)
        : d == FormatExt.kPRGB32 && s == FormatExt.kFRGB32
            ? exclusion(FormatExt.kPRGB32, FormatExt.kPRGB32)
            : d == FormatExt.kXRGB32 && s == FormatExt.kZERO32
                ? dstCopy(d, s)
                : d == FormatExt.kXRGB32 && s == FormatExt.kFRGB32
                    ? exclusion(FormatExt.kXRGB32, FormatExt.kPRGB32)
                    : d == FormatExt.kA8
                        ? srcOver(d, s)
                        : makeOp(CompOpExt.kExclusion, d, s);
  }

  // HACK: MSVC has a problem with code that does multiple ternary operations (? :)
  //       so we had to split it so Blend2D can compile. So please don't be active
  //       here and don't try to join these functions as you would break MSVC builds.
  static CompOpSimplifyInfo simplify1(int compOp, int d, int s) {
    return compOp == CompOpExt.kSrcCopy
        ? srcCopy(d, s)
        : compOp == CompOpExt.kSrcOver
            ? srcOver(d, s)
            : compOp == CompOpExt.kSrcIn
                ? srcIn(d, s)
                : compOp == CompOpExt.kSrcOut
                    ? srcOut(d, s)
                    : compOp == CompOpExt.kSrcAtop
                        ? srcAtop(d, s)
                        : compOp == CompOpExt.kDstCopy
                            ? dstCopy(d, s)
                            : compOp == CompOpExt.kDstOver
                                ? dstOver(d, s)
                                : compOp == CompOpExt.kDstIn
                                    ? dstIn(d, s)
                                    : compOp == CompOpExt.kDstOut
                                        ? dstOut(d, s)
                                        : compOp == CompOpExt.kDstAtop
                                            ? dstAtop(d, s)
                                            : dstCopy(d, s);
  }

  static CompOpSimplifyInfo simplify2(int compOp, int d, int s) {
    return compOp == CompOpExt.kXor
        ? xor(d, s)
        : compOp == CompOpExt.kClear
            ? clear(d, s)
            : compOp == CompOpExt.kPlus
                ? plus(d, s)
                : compOp == CompOpExt.kMinus
                    ? minus(d, s)
                    : compOp == CompOpExt.kModulate
                        ? modulate(d, s)
                        : compOp == CompOpExt.kMultiply
                            ? multiply(d, s)
                            : compOp == CompOpExt.kScreen
                                ? screen(d, s)
                                : compOp == CompOpExt.kOverlay
                                    ? overlay(d, s)
                                    : compOp == CompOpExt.kDarken
                                        ? darken(d, s)
                                        : compOp == CompOpExt.kLighten
                                            ? lighten(d, s)
                                            : simplify1(compOp, d, s);
  }

  static CompOpSimplifyInfo simplify3(int compOp, int d, int s) {
    return compOp == CompOpExt.kColorDodge
        ? colorDodge(d, s)
        : compOp == CompOpExt.kColorBurn
            ? colorBurn(d, s)
            : compOp == CompOpExt.kLinearBurn
                ? linearBurn(d, s)
                : compOp == CompOpExt.kLinearLight
                    ? linearLight(d, s)
                    : compOp == CompOpExt.kPinLight
                        ? pinLight(d, s)
                        : compOp == CompOpExt.kHardLight
                            ? hardLight(d, s)
                            : compOp == CompOpExt.kSoftLight
                                ? softLight(d, s)
                                : compOp == CompOpExt.kDifference
                                    ? difference(d, s)
                                    : compOp == CompOpExt.kExclusion
                                        ? exclusion(d, s)
                                        :

                                        // Extended operators, only used to simplify others.
                                        compOp == CompOpExt.kAlphaInv
                                            ? alphaInv(d, s)
                                            : simplify2(compOp, d, s);
  }

  // Just dispatches to the respective composition operator.
  static CompOpSimplifyInfo simplify(int compOp, int d, int s) {
    return simplify3(compOp, d, s);
  }
}
