// Prints the normalized listing of one pipeline compiled by the port:
//   dart run tool/jit_listing_one.dart <profile> <signature-hex> [raw]
// (a debugging aid for tool/gen_blend2d_jit_data.dart compare).
import '../test/support/blend2d_jit.dart';

void main(List<String> args) {
  final p = jitProfileByName(args[0]);
  final sig = int.parse(args[1], radix: 16);
  final listing = jitPipelineListing(sig, p);
  print(args.length > 2 ? listing : jitListingNormalize(listing));
}
