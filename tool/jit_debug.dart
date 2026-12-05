// Debugging aid: compiles one signature for the host (host features) and
// prints the exception or the listing.
//   dart run tool/jit_debug.dart <signature-hex>
import 'package:asmjit/asmjit.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';

void main(List<String> args) {
  jitCompileRethrow = true;
  final sig = int.parse(args[0], radix: 16);
  final code = CodeHolder(env: Environment.host());
  final logger = StringLogger();
  code.setLogger(logger);
  final host = CpuInfo.host();
  final ok = compileFillFuncCode(code, sig,
      features: host.features, cpuHints: host.hints);
  print(ok ? logger.data() : '!null');
}
