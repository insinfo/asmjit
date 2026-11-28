// Checks the data layer of the upstream UniCompiler test port against values
// produced by upstream's C++ code: `DataGenInt(kRandomSeed)` (the inputs of
// every SIMD test) and the fused multiply-add reference (`std::fma`, `fmaf`).
// The expected values were printed by the upstream classes compiled with
// clang (DataGenInt copied from asmjit_test_unicompiler.cpp, random.h) and
// by libm; the full sequences (600 x 3 generator values, 200000 x 2 FMA
// cases) matched bit for bit, these are samples of them.
import 'package:test/test.dart';

import '../support/upstream_unicompiler_data.dart';

String _h(int v, int digits) => BigInt.from(v)
    .toUnsigned(digits * 4)
    .toRadixString(16)
    .padLeft(digits, '0');

int _bits(String hex) => BigInt.parse(hex, radix: 16).toSigned(64).toInt();

void main() {
  test('DataGenInt matches upstream (seed 0x1234)', () {
    // Row i: next_uint64(), next_float32() bits, next_float64() bits, in this
    // order per row.
    const expected = {
      0: '0000000000000000 00000000 c19491a7484615c2',
      1: '7a97a0200bc68057 c9e80a76 3ff0000000000000',
      2: '0000000000000000 c87551e9 c1bbc6bb70bed696',
      3: '0000000000000000 40000000 fff0000000000000',
      32: 'e6c233f4d2961aa7 c932c477 fff0000000000000',
      33: 'a3845e78260d9088 cb18fc82 3fd450f9e348d2a8',
      34: '184f377d506be6be 3d532226 c1c3f4c6210fec7e',
      35: '386830940cd2adcc ca1ba67a 3fea6cbb41354eda',
      99: 'd786377cd28b0dfd 4adbf3f2 c1ad2a400f002e88',
      100: 'dfc4d119e78f7686 c9f44549 c1ae4c8907cdaee2',
      101: 'accd7bde738552ce c9c9c1b7 c1acfbd8fb588255',
      102: 'cc17b64a6a331485 ca0fa323 c1b80f463cc37386',
      596: '174268727069c25b ca717856 41c0524277aaaa09',
      597: '0000000000000000 00000000 0000000000000000',
      598: '751f8271d3cf8341 c95ad740 c162e0c0f4f2f948',
      599: '0000000000000001 00000000 c1bb438d698a6cb7',
    };
    final dg = DataGenInt(kRandomSeed);
    for (var i = 0; i < 600; i++) {
      final row = '${_h(dg.nextUint64(), 16)} '
          '${_h(f32Bits(dg.nextFloat32()), 8)} '
          '${_h(f64Bits(dg.nextFloat64()), 16)}';
      if (expected.containsKey(i)) expect(row, expected[i], reason: 'row $i');
    }
  });

  test('fmaF32 / fmaF64 match fmaf / fma', () {
    // a b c fmaf(a, b, c) (float32 bits), then x y z fma(x, y, z) (float64).
    const cases = [
      'b1110c35 433f8df8 34d91118 285feea0 1990ffab6e9c2ac1 e5a0be981712864e '
          '3f41ca2917bd78c8 bbe0462f2a203338',
      '9c1d2191 9174eef9 df8d52e5 df8d52e5 c4603252908ed8ba c96c53fe5c44e7fd '
          'f16570caaddccca5 f16570caaddccca5',
      '43232898 c32ffda9 ea26d778 ea26d778 3ca437f508f3f9af 3c1a3b1db738f879 '
          '3abbadc6f4dd7481 3abbadc6f51fbfc5',
      '95ca36b4 96867429 48e8adf6 48e8adf6 464361e24198aab5 d9e8820c26081b95 '
          '3337adf1fa9eb0e5 e03db05d6835f564',
      '4320e20a 624f9fed 0c46132a 66027b47 cc6953f5ec399799 680edd9c3d482e98 '
          'a71a79361cc7dcfa f4886e1e11ad7a0c',
      '3e08c24e 52c26d9d a01835f6 514fbb9b e72dcf413cc68fb9 0671b7746c55828f '
          '43618d11daa594cf 43618d11daa594cf',
      '9c10f411 852ccec6 0d796ed0 0d796ed0 7e5ad251805a6680 112adced6baca8b5 '
          '95b300ab196939ba 4f96840f288777c9',
      'c402000c f8bd9d07 13f5a930 7d40938d ca20ab11d199af54 bfbd4177d13c0eaa '
          '4a1debe306871cf8 4a20dd95c4ad0a65',
      'a6664131 814b7500 22457391 22457391 5ef662d2981a85d8 58ca87b2744b8fb2 '
          'd60d937946013b27 77d28f38db15c243',
      'd00ab4b8 3df270b4 4e835be7 4270dd40 6fc4060837e407e9 b9bd1d51f0260414 '
          '699237d02fa322a6 6630dafeeaf37b98',
    ];
    for (final c in cases) {
      final p = c.split(' ');
      final r = fmaF32(f32FromBits(_bits(p[0])), f32FromBits(_bits(p[1])),
          f32FromBits(_bits(p[2])));
      expect(_h(f32Bits(r), 8), p[3], reason: c);
      final rd = fmaF64(f64FromBits(_bits(p[4])), f64FromBits(_bits(p[5])),
          f64FromBits(_bits(p[6])));
      expect(_h(f64Bits(rd), 16), p[7], reason: c);
    }

    // Exact cancellation and signed zeros.
    expect(fmaF64(3.0, 5.0, -15.0), 0.0);
    expect(fmaF64(-0.0, 1.0, -0.0).isNegative, isTrue);
    expect(fmaF64(double.infinity, 0.0, 1.0).isNaN, isTrue);
    expect(fmaF64(double.infinity, 1.0, double.negativeInfinity).isNaN, isTrue);
  });

  test('nearbyint rounds half to even', () {
    expect(nearbyint(0.5), 0.0);
    expect(nearbyint(1.5), 2.0);
    expect(nearbyint(2.5), 2.0);
    expect(nearbyint(-2.5), -2.0);
    expect(nearbyint(-0.5).isNegative, isTrue);
    expect(nearbyint(4503599627370495.5), 4503599627370496.0);
    expect(nearbyint(2.4999999999999996), 2.0);
  });
}
