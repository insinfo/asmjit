/// AArch32 (A32) instruction API: names, validation and CPU features.
///
/// **No upstream counterpart** (upstream has no AArch32 backend). The
/// functions follow the `InstAPI` hooks of the other backends
/// (arm/a64_inst_api.dart): the names come from the instruction database,
/// [a32Validate] checks that an A32 form of the instruction matches the
/// operands (the encoder's matching, without writing anything) and
/// [a32QueryFeatures] reports the extensions of that form (database
/// `ext`).
library;

import '../core/error.dart';
import '../core/inst_api.dart';
import '../core/labels.dart';
import '../core/operand.dart';
import '../runtime/cpuinfo.dart' show ArmFeature, CpuFeatures;
import 'a32_emit.dart';
import 'a32_inst_db.g.dart';

final Map<String, int> _idsByName = {
  for (final (i, n) in kA32InstNames.indexed) n: i
};

/// `InstAPI::string_to_inst_id()`: the id of the instruction named [s]
/// (lowercase, without condition code or data type), or [InstAPI.kIdNone].
int a32StringToInstId(String s) => _idsByName[s] ?? InstAPI.kIdNone;

/// `InstAPI::inst_id_to_string()`: the name of the instruction [instId]
/// (its real id), or null.
String? a32InstIdToString(int instId) {
  final id = instId & 0xFFFF;
  return id < kA32InstNames.length ? kA32InstNames[id] : null;
}

/// `InstAPI::validate()`: [AsmJitError.ok] if an A32 form of [instId]
/// (composed with its data types and condition code) accepts [operands].
AsmJitError a32Validate(int instId, List<Object?> operands,
    {int options = 0, BaseReg? extraReg, int validationFlags = 0}) {
  try {
    a32Match(instId, [
      for (final o in operands)
        if (o != null) o
    ]);
    return AsmJitError.ok;
  } on A32EmitError catch (e) {
    return e.asmJitError;
  }
}

/// `InstAPI::query_features()`: the CPU features of the A32 form of
/// [instId] that matches [operands] (its database extensions).
AsmJitError a32QueryFeatures(
    int instId, List<Object?> operands, CpuFeatures out) {
  final A32Match m;
  try {
    m = a32Match(instId, [
      for (final o in operands)
        if (o != null && o is! Label) o
    ]);
  } on A32EmitError catch (e) {
    return e.asmJitError;
  }
  for (final ext in m.form.ext.split(' ')) {
    final feature = _features[ext];
    if (feature != null) out.add(feature);
  }
  return AsmJitError.ok;
}

/// Database extensions of `isa_aarch32.json` and their `CpuFeatures::ARM`.
const Map<String, int> _features = {
  'ASIMD': ArmFeature.kASIMD,
  'FP': ArmFeature.kFP,
  'FP16': ArmFeature.kFP16,
  'VFPv4': ArmFeature.kFP,
  'IDIVA': ArmFeature.kIDIVA,
  'CRC32': ArmFeature.kCRC32,
  'AES': ArmFeature.kAES,
  'SHA1': ArmFeature.kSHA1,
  'SHA256': ArmFeature.kSHA256,
  'BF16': ArmFeature.kBF16,
  'DOTPROD': ArmFeature.kDOTPROD,
  'FCMA': ArmFeature.kFCMA,
  'FHM': ArmFeature.kFHM,
  'I8MM': ArmFeature.kI8MM,
  'JSCVT': ArmFeature.kJSCVT,
  'RDM': ArmFeature.kRDM,
  'SB': ArmFeature.kSB,
  'RAS': ArmFeature.kRAS,
  'PAN': ArmFeature.kPAN,
  'CLRBHB': ArmFeature.kCLRBHB,
  'FP16CONV': ArmFeature.kFP16CONV,
};
