// The C layout of the pipeline data that generated pipelines read
// (`ContextData`, `FillData`, `FetchData` and `MaskCommand` of
// blend2d/pipeline/pipedefs_p.h and `BLImageData`): upstream's generated
// code uses `BL_OFFSET_OF()` of these structs; the port computes the same
// offsets for 64-bit and 32-bit targets. The field names are upstream's
// member paths (`REL_PATTERN(simple.v_extend_data)` ->
// `pc.layout.pattern('simple.v_extend_data')`). The offsets are checked
// against `offsetof()` of upstream's structs (test/blend2d/jit/).

part of 'jit.dart';

/// Offsets of the pipeline data structures for a pointer size.
final class PipeLayout {
  /// The size of a pointer (8 on 64-bit targets, 4 on 32-bit targets).
  final int ptrSize;

  PipeLayout._(this.ptrSize) {
    final p = ptrSize;

    // BLImageData: pixel_data, stride (intptr_t), size (w, h), format, flags.
    _ctx['dst.pixel_data'] = 0;
    _ctx['dst.stride'] = p;
    _ctx['dst.size.w'] = 2 * p;
    _ctx['dst.size.h'] = 2 * p + 4;
    _ctx['dst.format'] = 2 * p + 8;
    _ctx['dst.flags'] = 2 * p + 12;
    final imageDataSize = 2 * p + 16;
    _ctx['pixel_origin.x'] = imageDataSize;
    _ctx['pixel_origin.y'] = imageDataSize + 4;
    contextDataSize = imageDataSize + 8;

    // MaskCommand: _x0, _x1_and_type, _value (uintptr_t | const void*),
    // _mask_advance (uintptr_t).
    _maskCommand['_x0'] = 0;
    _maskCommand['_x1_and_type'] = 4;
    _maskCommand['_value.data'] = 8;
    _maskCommand['_value.ptr'] = 8;
    _maskCommand['_mask_advance'] = 8 + p;
    maskCommandSize = 8 + 2 * p;

    // FillData (a union of Common, BoxA, BoxU, Mask and Analytic).
    for (final s in const ['common', 'boxAA', 'boxAU', 'mask', 'analytic']) {
      _fill['$s.box.x0'] = 0;
      _fill['$s.box.y0'] = 4;
      _fill['$s.box.x1'] = 8;
      _fill['$s.box.y1'] = 12;
      _fill['$s.alpha'] = 16;
    }
    _fill['boxAU.masks'] = 20;
    _fill['boxAU.heights'] = 36;
    _fill['boxAU.start_width'] = 44;
    _fill['boxAU.inner_width'] = 48;
    _fill['mask.reserved'] = 20;
    _fill['mask.mask_command_data'] = 24;
    _fill['analytic.fill_rule_mask'] = 20;
    _fill['analytic.bit_top_ptr'] = 24;
    _fill['analytic.bit_stride'] = 24 + p;
    _fill['analytic.cell_top_ptr'] = 24 + 2 * p;
    _fill['analytic.cell_stride'] = 24 + 3 * p;
    fillDataSize = 24 + 4 * p;

    // FetchData::Solid.
    _solid['prgb64'] = 0;
    _solid['prgb32'] = 0;
    _solid['reserved32'] = 4;

    // FetchData::Pattern (alignas(16)): SourceData src, then a union of
    // Simple and Affine (both alignas(16)).
    _pattern['src.pixel_data'] = 0;
    _pattern['src.stride'] = p;
    _pattern['src.size.w'] = 2 * p;
    _pattern['src.size.h'] = 2 * p + 4;
    final u = _align16(2 * p + 8);

    const simple = <String, int>{
      'tx': 0,
      'ty': 4,
      'rx': 8,
      'ry': 12,
      'ix': 16,
      'wa': 32,
      'wb': 36,
      'wc': 40,
      'wd': 44,
      'v_extend_data': 48,
    };
    for (final e in simple.entries) {
      _pattern['simple.${e.key}'] = u + e.value;
    }
    final v = u + 48;
    _pattern['simple.v_extend_data.stride'] = v;
    _pattern['simple.v_extend_data.y_stop'] = v + 2 * p;
    _pattern['simple.v_extend_data.y_rewind_offset'] = v + 4 * p;
    _pattern['simple.v_extend_data.pixel_ptr_rewind_offset'] = v + 5 * p;

    const affine = <String, int>{
      'xx': 0,
      'xy': 8,
      'yx': 16,
      'yy': 24,
      'tx': 32,
      'ty': 40,
      'ox': 48,
      'oy': 56,
      'rx': 64,
      'ry': 72,
      'xx2': 80,
      'xy2': 88,
      'min_x': 96,
      'min_y': 100,
      'max_x': 104,
      'max_y': 108,
      'cor_x': 112,
      'cor_y': 116,
      'tw': 120,
      'th': 128,
      'addr_mul16': 136,
      'addr_mul32': 136,
    };
    for (final e in affine.entries) {
      _pattern['affine.${e.key}'] = u + e.value;
    }

    // FetchData::Gradient (alignas(16)): LUT lut, then a union of Linear,
    // Radial and Conic (alignas(16)).
    _gradient['lut.data'] = 0;
    _gradient['lut.size'] = p;
    final g = _align16(p + 4);

    const linear = <String, int>{
      'pt': 0,
      'dy': 16,
      'dy.u64': 16,
      'dt': 24,
      'dt.u64': 24,
      'maxi': 32,
      'rori': 36,
    };
    for (final e in linear.entries) {
      _gradient['linear.${e.key}'] = g + e.value;
    }

    const radial = <String, int>{
      'tx': 0,
      'ty': 8,
      'yx': 16,
      'yy': 24,
      'amul4': 32,
      'inv2a': 40,
      'sq_fr': 48,
      'sq_inv2a': 56,
      'b0': 64,
      'dd0': 72,
      'by': 80,
      'ddy': 88,
      'f32_ddd': 96,
      'f32_bd': 100,
      'maxi': 104,
      'rori': 108,
    };
    for (final e in radial.entries) {
      _gradient['radial.${e.key}'] = g + e.value;
    }

    const conic = <String, int>{
      'tx': 0,
      'ty': 8,
      'yx': 16,
      'yy': 24,
      'q_coeff': 32,
      'n_div_1_2_4': 48,
      'offset': 60,
      'xx': 64,
      'maxi': 68,
      'rori': 72,
    };
    for (final e in conic.entries) {
      _gradient['conic.${e.key}'] = g + e.value;
    }

    fetchDataSize = _align16(math.max(
        math.max(_pattern['affine.addr_mul32']! + 8, v + 6 * p), g + 112));
  }

  static int _align16(int x) => (x + 15) & ~15;

  /// The layout of 64-bit targets.
  static final PipeLayout p64 = PipeLayout._(8);

  /// The layout of 32-bit targets.
  static final PipeLayout p32 = PipeLayout._(4);

  final Map<String, int> _ctx = {};
  final Map<String, int> _maskCommand = {};
  final Map<String, int> _fill = {};
  final Map<String, int> _solid = {};
  final Map<String, int> _pattern = {};
  final Map<String, int> _gradient = {};

  /// `sizeof(ContextData)`.
  late final int contextDataSize;

  /// `sizeof(MaskCommand)`.
  late final int maskCommandSize;

  /// `sizeof(FillData)`.
  late final int fillDataSize;

  /// `sizeof(FetchData)`.
  late final int fetchDataSize;

  static int _get(Map<String, int> m, String struct, String field) {
    final v = m[field];
    if (v == null) throw ArgumentError('unknown field $struct::$field');
    return v;
  }

  /// `BL_OFFSET_OF(ContextData, field)`.
  int ctx(String field) => _get(_ctx, 'ContextData', field);

  /// `BL_OFFSET_OF(MaskCommand, field)`.
  int maskCommand(String field) => _get(_maskCommand, 'MaskCommand', field);

  /// `BL_OFFSET_OF(FillData, field)` (`mask.box.y0`, `analytic.alpha`...).
  int fill(String field) => _get(_fill, 'FillData', field);

  /// `BL_OFFSET_OF(FillData::BoxA, field)`.
  int fillBoxA(String field) => fill('boxAA.$field');

  /// `BL_OFFSET_OF(FillData::Mask, field)`.
  int fillMask(String field) => fill('mask.$field');

  /// `BL_OFFSET_OF(FillData::Analytic, field)`.
  int fillAnalytic(String field) => fill('analytic.$field');

  /// `BL_OFFSET_OF(FetchData::Solid, field)` (`REL_SOLID`).
  int solid(String field) => _get(_solid, 'FetchData::Solid', field);

  /// `BL_OFFSET_OF(FetchData::Pattern, field)` (`REL_PATTERN`).
  int pattern(String field) => _get(_pattern, 'FetchData::Pattern', field);

  /// `BL_OFFSET_OF(FetchData::Gradient, field)` (`REL_GRADIENT`).
  int gradient(String field) => _get(_gradient, 'FetchData::Gradient', field);

  /// All fields, as `<struct>::<field> -> offset` (for tests).
  Map<String, int> allFields() => {
        for (final e in _ctx.entries) 'ContextData::${e.key}': e.value,
        for (final e in _maskCommand.entries) 'MaskCommand::${e.key}': e.value,
        for (final e in _fill.entries) 'FillData::${e.key}': e.value,
        for (final e in _solid.entries) 'FetchData::Solid::${e.key}': e.value,
        for (final e in _pattern.entries)
          'FetchData::Pattern::${e.key}': e.value,
        for (final e in _gradient.entries)
          'FetchData::Gradient::${e.key}': e.value,
      };
}
