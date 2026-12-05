// Writes the hand-crafted PNG/BMP corpus of test/blend2d/codec_corpus.dart
// to stdout for tool/upstream_blend2d/codec_corpus_dump.cpp, which runs it
// (`dart tool/gen_codec_corpus.dart`) and records what upstream decodes.
//
// Stream format, per file (little endian): u32 name size, name bytes,
// u32 frames to decode, u32 data size, data bytes.
//
// `dart tool/gen_codec_corpus.dart <dir>` writes the files into <dir>
// instead (`<name>.png` / `<name>.bmp`), handy to inspect them.

import 'dart:io';
import 'dart:typed_data';

import '../test/blend2d/codec_corpus.dart';

void main(List<String> args) {
  final List<CorpusFile> files = codecCorpus();

  if (args.isNotEmpty) {
    final Directory dir = Directory(args[0])..createSync(recursive: true);
    for (final CorpusFile f in files) {
      final String ext = f.name.startsWith('bmp') ? 'bmp' : 'png';
      File('${dir.path}/${f.name}.$ext').writeAsBytesSync(f.data);
    }
    return;
  }

  final BytesBuilder out = BytesBuilder(copy: false);
  void u32(int v) {
    final ByteData b = ByteData(4)..setUint32(0, v, Endian.little);
    out.add(b.buffer.asUint8List());
  }

  for (final CorpusFile f in files) {
    u32(f.name.length);
    out.add(f.name.codeUnits);
    u32(f.frames);
    u32(f.data.length);
    out.add(f.data);
  }
  stdout.add(out.takeBytes());
}
