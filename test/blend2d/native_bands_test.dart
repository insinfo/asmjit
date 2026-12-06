// The scenes of test/data/blend2d_context.txt rendered through the native
// band phase (lib/src/blend2d/raster/native/nativebands.dart): the
// commands of the synchronous context are recorded into a native batch and
// processed by the generated band loop on 1, 2 and 4 workers (the calling
// thread plus native threads). The output must equal the synchronous
// context with the same JIT pipelines and band height.
import 'package:asmjit/src/blend2d/core/context.dart';
import 'package:asmjit/src/blend2d/core/fontface.dart';
import 'package:asmjit/src/blend2d/core/result.dart';
import 'package:asmjit/src/blend2d/pipeline/jit/jit.dart';
import 'package:asmjit/src/blend2d/raster/native/nativebands.dart';
import 'package:asmjit/src/blend2d/raster/rastercontext.dart';
import 'package:asmjit/src/blend2d/threading/nativethread.dart';
import 'package:test/test.dart';

import 'context_data.dart';
import 'geometry_data.dart';

/// Scenes where the asynchronous context of upstream renders differently
/// from its synchronous one by design (see the test).
const Set<String> _asyncDiffers = <String>{'blit_7'};

void main() {
  final List<String> lines = readData('blend2d_context.txt');
  final BLFontFace face = BLFontFace();

  setUpAll(() {
    expect(face.createFromFile('test/data/fonts/ABeeZee-Regular.ttf'),
        BLResultCode.kSuccess);
  });

  int maxWorkerThreads = 0;

  String render(String scene, String libm, int threads, {bool? native}) {
    final LibmReplay replay = LibmReplay(libm.split(' '));
    NativeBandRenderer? renderer;
    try {
      return withLibm(
          replay,
          () => SceneRunner(face, scene,
                  createFlags: 0,
                  threadCount: threads,
                  afterBegin: native == true
                      ? (BLContext ctx) {
                          renderer = NativeBandRenderer.attach(
                              ctx.d.impl! as BLRasterContextImpl,
                              threadCount: threads);
                        }
                      : null,
                  beforeEnd: native == true
                      ? (BLContext ctx) {
                          renderer!.flush();
                          maxWorkerThreads =
                              renderer!.workerThreadCount > maxWorkerThreads
                                  ? renderer!.workerThreadCount
                                  : maxWorkerThreads;
                          renderer!.detach();
                        }
                      : null)
              .run());
    } catch (err, st) {
      return 'exception: $err\n$st';
    }
  }

  final String? skip =
      PipeDynamicRuntime.isAvailable && NativeBandCode.instance != null
          ? null
          : 'needs JIT pipelines and native band support';

  for (final int threads in const <int>[1, 2, 4]) {
    test('scenes through the native band phase, $threads worker(s)', () {
      if (threads > 1 && !const BLNativeThreadBackend().isAvailable) {
        markTestSkipped('no native threads on this host');
        return;
      }
      final List<String> failures = <String>[];
      int same = 0;
      maxWorkerThreads = 0;
      for (final String line in lines.skip(1)) {
        final (String scene, _, String libm) = splitScene(line);
        final String name = scene.substring(0, scene.indexOf(' '));
        final String sync = render(scene, libm, threads);
        final String native = render(scene, libm, threads, native: true);
        if (sync == native) {
          same++;
        } else if (!_asyncDiffers.contains(name)) {
          failures.add('$name:\n  native $native\n  sync   $sync');
        }
      }
      printOnFailure('identical: $same');
      expect(maxWorkerThreads, threads - 1);
      expect(failures, isEmpty,
          reason: '${failures.length} scenes differ:\n'
              '${failures.take(8).join('\n')}');
    }, skip: skip, timeout: const Timeout(Duration(minutes: 10)));
  }
}
