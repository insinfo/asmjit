/// AArch64 instruction validation, read/write information and CPU features.
///
/// Port of `a64::InstInternal::validate()`, `query_rw_info()` and
/// `query_features()` (asmjit/arm/a64instapi.cpp). Upstream implements only
/// `query_rw_info()`; `validate()` and `query_features()` are TODOs that
/// return `Error::kOk`, and so are these ports.
library;

import '../core/error.dart';
import '../core/inst_api.dart';
import '../core/operand.dart';
import '../runtime/cpuinfo.dart' show CpuFeatures;
import 'a64.dart';
import 'a64_emit.dart';
import 'a64_encoding_data.g.dart';
import 'a64_instdb.dart';

/// `a64::InstInternal::validate()`.
///
/// Upstream: "TODO" - it accepts every instruction and returns `kOk`.
AsmJitError a64Validate(int instId, List<Object?> operands,
    {int options = 0, BaseReg? extraReg, int validationFlags = 0}) {
  return AsmJitError.ok;
}

/// `a64::InstInternal::query_features()`.
///
/// Upstream: "TODO: [ARM] QueryFeatures not implemented yet." - [out] is
/// left untouched and `kOk` is returned.
AsmJitError a64QueryFeatures(
    int instId, List<Object?> operands, CpuFeatures out) {
  return AsmJitError.ok;
}

/// `InstRWInfoData` of `inst_rw_info_table` (indexed by `kRWI_*`).
const List<List<int>> _instRWInfoTable = [
  [_r, _r, _r, _r, _r, _r], // kRWI_R
  [_r, _w, _r, _r, _r, _r], // kRWI_RW
  [_r, _x, _r, _r, _r, _r], // kRWI_RX
  [_r, _r, _w, _r, _r, _r], // kRWI_RRW
  [_r, _w, _x, _r, _r, _r], // kRWI_RWX
  [_w, _r, _r, _r, _r, _r], // kRWI_W
  [_w, _r, _w, _r, _r, _r], // kRWI_WRW
  [_w, _r, _x, _r, _r, _r], // kRWI_WRX
  [_w, _r, _r, _w, _r, _r], // kRWI_WRRW
  [_w, _r, _r, _x, _r, _r], // kRWI_WRRX
  [_w, _w, _r, _r, _r, _r], // kRWI_WW
  [_x, _r, _r, _r, _r, _r], // kRWI_X
  [_x, _r, _x, _r, _r, _r], // kRWI_XRX
  [_x, _x, _r, _r, _x, _r], // kRWI_XXRRX

  [_w, _r, _r, _r, _r, _r], // kRWI_LDn
  [_r, _w, _r, _r, _r, _r], // kRWI_STn
  [_r, _r, _r, _r, _r, _r], // kRWI_TODO
];

const int _r = OpRWFlags.kRead;
const int _w = OpRWFlags.kWrite;
const int _x = OpRWFlags.kRW;

/// `element_type_size_table`.
const List<int> _elementTypeSizeTable = [0, 1, 2, 4, 8, 4, 4, 0];

/// `VecElementType` of a vector register: the explicit element type or the
/// one of its arrangement.
int _elementType(A64Vec v) =>
    v.elementType ??
    switch (v.layout) {
      A64Layout.b8 || A64Layout.b16 => 1,
      A64Layout.h4 || A64Layout.h8 => 2,
      A64Layout.s2 || A64Layout.s4 => 3,
      A64Layout.d1 || A64Layout.d2 => 4,
      _ => 0,
    };

void _memRWFlags(OpRWInfo op, A64Mem memOp) {
  if (memOp.hasBase) {
    op.addOpFlags(OpRWFlags.kMemBaseRead);
    if ((memOp.hasIndex || memOp.displacement != 0) &&
        memOp.addrMode != A64AddrMode.offset) {
      op.addOpFlags(OpRWFlags.kMemBaseWrite);
    }
  }

  if (memOp.hasIndex) {
    op.addOpFlags(OpRWFlags.kMemIndexRead);
  }
}

void _resetOp(OpRWInfo op, int rwFlags) {
  op.opFlags = rwFlags & ~OpRWFlags.kZExt;
  op.physId = 0xFF;
  op.rmSize = 0;

  op.readByteMask = op.isRead ? -1 : 0;
  op.writeByteMask = op.isWrite ? -1 : 0;
  op.extendByteMask = 0;
  op.consecutiveLeadCount = 0;
}

/// `a64::InstInternal::query_rw_info()`: fills [out] with the read/write
/// information of the port's instruction [instId] ([A64InstId]) with
/// [operands].
AsmJitError a64QueryRWInfo(int instId, List<Object> operands, InstRWInfo out) {
  // Get the instruction data.
  final realId = A64Emitter.upstreamInstId(instId, operands);

  if (realId <= 0 || realId >= kA64UpInstInfo.length) {
    return AsmJitError.invalidInstruction;
  }

  final opCount = operands.length;
  out.instFlags = InstRWFlags.kNone;
  out.opCount = opCount;
  out.rmFeature = '';
  out.extraReg.clear();
  out.readFlags = CpuRWFlags.kNone; // TODO: [ARM] Read PSTATUS.
  out.writeFlags = CpuRWFlags.kNone; // TODO: [ARM] Write PSTATUS

  final instInfo = kA64UpInstInfo[realId];
  final rwInfo = _instRWInfoTable[instInfo.rwInfoIndex];

  if ((instInfo.flags & kInstFlagConsecutive) != 0 && opCount > 2) {
    for (var i = 0; i < opCount; i++) {
      final op = out.operands[i];
      final srcOp = operands[i];

      if (srcOp is! BaseReg && srcOp is! A64Mem) {
        op.clear();
        continue;
      }

      final rwFlags = i < opCount - 1 ? rwInfo[0] : rwInfo[1];
      _resetOp(op, rwFlags);

      if (srcOp is BaseReg) {
        if (i == 0) {
          op.consecutiveLeadCount = opCount - 1;
        } else {
          op.addOpFlags(OpRWFlags.kConsecutive);
        }
      } else {
        _memRWFlags(op, srcOp as A64Mem);
      }
    }
  } else {
    for (var i = 0; i < opCount; i++) {
      final op = out.operands[i];
      final srcOp = operands[i];

      if (srcOp is! BaseReg && srcOp is! A64Mem) {
        op.clear();
        continue;
      }

      _resetOp(op, rwInfo[i]);

      if (srcOp is BaseReg) {
        if (srcOp is A64Vec && srcOp.elementIndex >= 0) {
          // Only part of the vector is accessed if element index [] is used.
          final elementType = _elementType(srcOp);
          final elementIndex = srcOp.elementIndex;

          final elementSize = _elementTypeSizeTable[elementType];
          final accessMask =
              ((1 << elementSize) - 1) << (elementIndex * elementSize);

          op.readByteMask &= accessMask;
          op.writeByteMask &= accessMask;
        }

        // TODO: [ARM] RW info is not finished.
      } else {
        _memRWFlags(op, srcOp as A64Mem);
      }
    }
  }

  return AsmJitError.ok;
}
