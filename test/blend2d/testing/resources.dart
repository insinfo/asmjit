// blend2d-testing/resources: upstream embeds ABeeZee-Regular.ttf as a C
// array (abeezee_regular_ttf.h); the port reads the same file, committed as
// test/data/fonts/ABeeZee-Regular.ttf (byte-identical to
// blend2d-testing/resources/ABeeZee-Regular.ttf). Paths are relative to the
// repository root, the working directory of `dart test`.
library;

import 'dart:io';
import 'dart:typed_data';

const String kResourceAbeezeeRegularTtfPath =
    'test/data/fonts/ABeeZee-Regular.ttf';

Uint8List? _abeezee;

/// `resource_abeezee_regular_ttf`.
Uint8List resourceAbeezeeRegularTtf() =>
    _abeezee ??= File(kResourceAbeezeeRegularTtfPath).readAsBytesSync();
