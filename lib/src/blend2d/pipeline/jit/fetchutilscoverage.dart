// Port of blend2d/pipeline/jit/fetchutilscoverage_p.h and
// fetchutilscoverage.cpp.

part of 'jit.dart';

/// Global alpha (`GlobalAlpha`): the scalar, packed and unpacked forms are
/// created lazily at the hook where it was initialized.
final class GlobalAlpha {
  PipeCompiler? _pc;
  BaseNode? _hook;
  BaseMem? _mem;
  BaseReg? _sa;
  BaseReg? _pa;
  BaseReg? _ua;

  void _initInternal(PipeCompiler pc) {
    _pc = pc;
    _pc!.cc.comment('[[Global Alpha]]');
    _hook = pc.cc.cursor;
  }

  void initFromMem(PipeCompiler pc, BaseMem mem) {
    // Can only be initialized once.
    assert(!isInitialized);

    _initInternal(pc);
    _mem = mem;
  }

  void initFromScalar(PipeCompiler pc, BaseReg sa) {
    // Can only be initialized once.
    assert(!isInitialized);

    _initInternal(pc);
    _sa = sa;
  }

  void initFromPacked(PipeCompiler pc, BaseReg pa) {
    // Can only be initialized once.
    assert(!isInitialized);

    _initInternal(pc);
    _pa = pa;
  }

  void initFromUnpacked(PipeCompiler pc, BaseReg ua) {
    // Can only be initialized once.
    assert(!isInitialized);

    _initInternal(pc);
    _ua = ua;
  }

  bool get isInitialized => _hook != null;

  BaseReg sa() {
    assert(isInitialized);

    if (_sa == null) {
      final pc = _pc!;
      scopedInject(pc.cc, () => _hook, (n) => _hook = n, () {
        _sa = pc.newGp32('ga.sa');

        if (_ua != null) {
          pc.sExtractU16(_sa!, _ua!, 0);
        } else if (_pa != null) {
          // NOTE: Upstream extracts from `_ua` here (which is invalid in
          // this branch); kept as upstream.
          pc.sExtractU8(_sa!, _ua!, 0);
        } else {
          pc.loadU8(_sa!, _mem!);
        }
      });
    }

    return _sa!;
  }

  BaseReg pa() {
    assert(isInitialized);

    if (_pa == null) {
      final pc = _pc!;
      scopedInject(pc.cc, () => _hook, (n) => _hook = n, () {
        _pa = pc.newVec('ga.pa');

        if (_ua != null) {
          pc.vPacksI16U8(_pa!, _ua!, _ua!);
        } else if (_sa != null) {
          pc.vBroadcastU8z(_pa!, _sa!);
        } else {
          pc.vBroadcastU8(_pa!, _mem!);
        }
      });
    }

    return _pa!;
  }

  BaseReg ua() {
    assert(isInitialized);

    if (_ua == null) {
      final pc = _pc!;
      scopedInject(pc.cc, () => _hook, (n) => _hook = n, () {
        _ua = pc.newVec('ga.ua');

        if (_pa != null) {
          pc.vCvtU8LoToU16(_ua!, _pa!);
        } else if (_sa != null) {
          pc.vBroadcastU16z(_ua!, _sa!);
        } else {
          pc.vBroadcastU16(_ua!, _mem!);
        }
      });
    }

    return _ua!;
  }
}
