// Allocation audit of the asynchronous rendering context
// (doc/design_multithread.md "GC e alocação", §15): Dart objects allocated
// during the flush of a batch - the job phase and the band phase of the
// workers (worker isolates and the user thread as worker 0) - per job and
// per batch, and the garbage collections in that window.
//
//   dart run tool/audit_blend2d_mt_alloc.dart [threads=N]
//       [backend=isolates|hybrid] [jit] [batches=B]
//   (from the repository root; JIT VM: the VM service doesn't profile
//   allocations of AOT executables)
//
// The tool starts the VM service of its own process, renders a workload
// (B batches of 10240 commands, with jobs: paths with more than 10
// vertices, strokes, text; or none: rectangles) and compares the
// allocation profile of the isolate group (cumulative counters shared by
// all isolates) before and after the flush of each batch. Allocations made
// while recording are not counted. The counters are only indicative when a
// collection happens during the flush (they can even decrease).
//
// `gc`: collections and their pauses instead (works in AOT executables -
// the way to measure the steady state without the JIT compiler):
//
//   dart compile exe tool/audit_blend2d_mt_alloc.dart -o /tmp/audit
//   /tmp/audit gc [threads=N] [backend=...] [jit] [batches=B]
//
// re-runs the tool as a child process per workload with
// `DART_VM_OPTIONS=--verbose_gc` (which prints one line per collection to
// stderr) and sums the collections (scavenges and old-space ones)
// triggered by the user thread's isolate and by the worker isolates and
// their pause times (a collection pauses every isolate of the group). The
// child records and flushes B batches after warm-up; the collections of a
// child that only warms up are subtracted.

import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:isolate' as iso;
import 'dart:typed_data';

import 'package:asmjit/blend2d.dart';
import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

/// Classes allocated by the JIT compiler and by the VM service client
/// (decoding a profile), not by the rendering code.
const Set<String> _kServiceClasses = <String>{
  '_List',
  '_Map',
  '_GrowableList',
  '_Record',
  '_Set',
  '_ImmutableList',
  'ClassRef',
  'LibraryRef',
  'ScriptRef',
  'SourceLocation',
  'ClassHeapStats',
  'AllocationProfile',
  'MemoryUsage',
  'Response',
  '_Uint8ArrayView',
  '_TypeParameter',
  '_Closure',
  '_Future',
  '_Completer',
  '_SyncCompleter',
  '_AsyncCompleter',
  'Timer',
  '_Timer',
  'ICData',
  'Function',
  'Context',
  'Code',
  'Instructions',
  'PcDescriptors',
  'CodeSourceMap',
  'CompressedStackMaps',
  'ObjectPool',
  'ExceptionHandlers',
  'LocalVarDescriptors',
  'MegamorphicCache',
  'SubtypeTestCache',
  'TypeArguments',
  '_Type',
  'Field',
  'Script',
  '_OneByteString',
  '_TwoByteString',
  'Array',
  'TypeParameters',
  'UnlinkedCall',
  'MonomorphicSmiableCall',
  'Bytecode',
  'WeakArray',
  'LoadingUnit',
  'KernelProgramInfo',
  'FfiTrampolineData',
};

const int _w = 512;
const int _h = 512;

final class _Lcg {
  _Lcg(this.s);
  int s;
  int next() => s = (s * 1664525 + 1013904223) & 0xFFFFFFFF;
  double unit() => (next() >>> 8) / 16777216.0;
}

/// Records one batch (10240 commands) of [workload].
int _record(BLContext ctx, String workload, BLFont font, _Lcg r) {
  final Uint8List text = Uint8List.fromList('Hello World!'.codeUnits);
  final List<BLPoint> poly = List<BLPoint>.generate(14, (_) => BLPoint());
  const int n = 10240;
  int jobs = 0;
  for (int i = 0; i < n; i++) {
    final double x = r.unit() * (_w - 32);
    final double y = r.unit() * (_h - 32);
    ctx.setFillStyle(BLRgba32(r.next() | 0x80000000));
    switch (workload) {
      case 'rects':
        ctx.fillRect(BLRect(x, y, 17.5, 13.25));
      case 'paths':
        for (int k = 0; k < poly.length; k++) {
          poly[k] = BLPoint(x + r.unit() * 32, y + r.unit() * 32);
        }
        ctx.fillPolygon(poly);
        jobs++;
      case 'strokes':
        ctx.setStrokeStyle(BLRgba32(r.next() | 0x80000000));
        ctx.strokeCircle(BLCircle(x + 16, y + 16, 15));
        jobs++;
      case 'text':
        ctx.fillUtf8Text(
            BLPoint(x, y + 24), font, BLContextTextView(text, 0, text.length));
        jobs++;
    }
  }
  return jobs;
}

/// `gc`: runs the child and parses the collections it prints (stderr).
Future<void> _gcParent(List<String> args) async {
  final String exe = Platform.resolvedExecutable;
  final bool aot = !exe.endsWith('dart') && !exe.endsWith('dart.exe');
  final RegExp gcLine = RegExp(r'^\[\s*(\S+)\s*,\s*([A-Za-z]+)\(([^)]*)\),'
      r'\s*\d+,\s*[\d.]+,\s*([\d.]+),');
  int batches = 5;
  for (final String a in args) {
    if (a.startsWith('batches=')) batches = int.parse(a.substring(8));
  }

  // Collections of a child: [by the user thread, by workers, pause ms,
  // longest pause ms] and its stdout.
  Future<(List<double>, String)> child(String workload, int n) async {
    final List<String> childArgs = <String>[
      for (final String a in args)
        if (a != 'gc' && !a.startsWith('batches=')) a,
      'batches=$n',
      'workload=$workload',
      'gc-child'
    ];
    final ProcessResult r = await Process.run(
        exe,
        <String>[
          if (!aot) ...<String>['--verbose_gc', Platform.script.toFilePath()],
          ...childArgs
        ],
        environment:
            aot ? <String, String>{'DART_VM_OPTIONS': '--verbose_gc'} : null);
    final List<double> s = List<double>.filled(4, 0);
    for (final String line in (r.stderr as String).split('\n')) {
      final RegExpMatch? m = gcLine.firstMatch(line);
      if (m == null) continue;
      s[m.group(1) == 'BLThread' ? 1 : 0] += 1;
      final double ms = double.parse(m.group(4)!);
      s[2] += ms;
      if (ms > s[3]) s[3] = ms;
    }
    return (s, (r.stdout as String).trim());
  }

  print('${args.join(' ')}: collections during $batches batches '
      '(recording + flush; a run without them subtracted)');
  for (final String workload in <String>['rects', 'paths', 'strokes', 'text']) {
    final (List<double> base, _) = await child(workload, 0);
    final (List<double> s, String out) = await child(workload, batches);
    print('$workload: $out; triggered by the user thread '
        '${(s[0] - base[0]).toInt()} / by workers ${(s[1] - base[1]).toInt()}, '
        'pauses ${(s[2] - base[2]).toStringAsFixed(1)} ms '
        '(longest ${s[3].toStringAsFixed(1)} ms)');
  }
}

/// The child of `gc`: warm-up, then [batches] batches of [workload].
Future<void> _gcChild(
    int threads, int backend, bool jit, int batches, String workload) async {
  await BLContext.warmUpThreads(threads);
  final BLFontFace face = BLFontFace()
    ..createFromFile('test/data/fonts/ABeeZee-Regular.ttf');
  final BLFont font = BLFont()..createFromFace(face, 20.0);
  final BLImage img = BLImage.withSize(_w, _h, BLFormat.kPRGB32);
  final BLContext ctx = BLContext.forImage(
      img,
      BLContextCreateInfo(
          flags: jit ? 0 : BLContextCreateFlags.kDisableJit,
          threadCount: threads,
          threadingBackend: backend));
  final _Lcg r = _Lcg(7);
  for (int b = 0; b < 3; b++) {
    _record(ctx, workload, font, r);
    ctx.flush(BLContextFlushFlags.kSync);
  }
  final Stopwatch total = Stopwatch()..start();
  final Stopwatch flush = Stopwatch();
  for (int b = 0; b < batches; b++) {
    _record(ctx, workload, font, r);
    flush.start();
    ctx.flush(BLContextFlushFlags.kSync);
    flush.stop();
  }
  if (batches != 0) {
    final double perBatch = total.elapsedMicroseconds / batches / 1000;
    final double flushMs = flush.elapsedMicroseconds / batches / 1000;
    print('${perBatch.toStringAsFixed(1)} ms/batch '
        '(flush ${flushMs.toStringAsFixed(1)} ms)');
  }
  ctx.end();
}

Future<void> main(List<String> args) async {
  if (args.contains('gc')) return _gcParent(args);
  int threads = 4;
  int backend = BLContextThreadingBackend.kIsolates;
  int batches = 3;
  final bool jit = args.contains('jit');
  for (final String a in args) {
    if (a.startsWith('threads=')) threads = int.parse(a.substring(8));
    if (a.startsWith('batches=')) batches = int.parse(a.substring(8));
    if (a == 'backend=hybrid') backend = BLContextThreadingBackend.kHybrid;
    if (a == 'backend=native') {
      backend = BLContextThreadingBackend.kNativeThreads;
    }
  }

  if (args.contains('gc-child')) {
    final String workload =
        args.firstWhere((String a) => a.startsWith('workload=')).substring(9);
    return _gcChild(threads, backend, jit, batches, workload);
  }

  final developer.ServiceProtocolInfo info =
      await developer.Service.controlWebServer(
          enable: true, silenceOutput: true);
  final Uri http = info.serverUri!;
  final Uri ws = http.replace(
      scheme: 'ws', path: '${http.path.isEmpty ? '/' : http.path}ws');
  final VmService service = await vmServiceConnectUri(ws.toString());
  final String isolateId = developer.Service.getIsolateId(iso.Isolate.current)!;

  // GC events are counted in a separate pass (the events of the stream
  // are decoded in this isolate, which would add to the profile).
  int gcCount = 0;
  service.onGCEvent.listen((Event e) => gcCount++);

  await BLContext.warmUpThreads(threads);
  final BLFontFace face = BLFontFace()
    ..createFromFile('test/data/fonts/ABeeZee-Regular.ttf');
  final BLFont font = BLFont()..createFromFace(face, 20.0);
  final BLImage img = BLImage.withSize(_w, _h, BLFormat.kPRGB32);

  print('threads=$threads backend=$backend jit=$jit batches=$batches '
      '(allocations of the isolate group during flushes)');
  for (final String workload in <String>['rects', 'paths', 'strokes', 'text']) {
    final BLContext ctx = BLContext.forImage(
        img,
        BLContextCreateInfo(
            flags: jit ? 0 : BLContextCreateFlags.kDisableJit,
            threadCount: threads,
            threadingBackend: backend));
    final _Lcg r = _Lcg(7);
    // Warm-up batches (worker states, caches, the JIT compiler).
    for (int b = 0; b < 4; b++) {
      _record(ctx, workload, font, r);
      ctx.flush(BLContextFlushFlags.kSync);
    }

    final Map<String, int> counts = <String, int>{};
    final Map<String, int> bytes = <String, int>{};
    void add(AllocationProfile p, int sign) {
      for (final ClassHeapStats s in p.members!) {
        final int n = s.instancesAccumulated ?? 0;
        if (n == 0) continue;
        final String name = s.classRef?.name ?? '?';
        if (_kServiceClasses.contains(name)) continue;
        counts[name] = (counts[name] ?? 0) + sign * n;
        bytes[name] = (bytes[name] ?? 0) + sign * (s.accumulatedSize ?? 0);
      }
    }

    // The counters are cumulative and shared by the isolate group (worker
    // isolates included): the difference between a profile taken before
    // and one taken after the flush counts what the flush allocated, plus
    // what decoding the first profile allocated in this isolate (classes
    // of the VM service client, filtered out).
    int jobs = 0;
    for (int b = 0; b < batches; b++) {
      jobs += _record(ctx, workload, font, r);
      add(await service.getAllocationProfile(isolateId), -1);
      ctx.flush(BLContextFlushFlags.kSync);
      add(await service.getAllocationProfile(isolateId), 1);
    }
    counts.removeWhere((String k, int v) => v < batches);

    // GC pass.
    await service.streamListen(EventStreams.kGC);
    gcCount = 0;
    final Stopwatch sw = Stopwatch()..start();
    int flushUs = 0;
    for (int b = 0; b < batches; b++) {
      _record(ctx, workload, font, r);
      sw.reset();
      ctx.flush(BLContextFlushFlags.kSync);
      flushUs += sw.elapsedMicroseconds;
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await service.streamCancel(EventStreams.kGC);
    ctx.end();

    final List<String> names = counts.keys.toList()
      ..sort((String a, String b) => counts[b]!.compareTo(counts[a]!));
    final int total = counts.values.fold(0, (int a, int b) => a + b);
    final int totalBytes = bytes.values.fold(0, (int a, int b) => a + b);
    print('== $workload: ${jobs ~/ batches} jobs/batch, '
        '${total ~/ batches} objects/batch '
        '(${(totalBytes / batches / 1024).toStringAsFixed(1)} KiB/batch'
        '${jobs == 0 ? '' : ', ~${(total / (jobs * (threads - 1) / threads)).toStringAsFixed(2)}/job'}), '
        'GCs during $batches recordings + flushes: $gcCount, '
        'flush ${(flushUs / batches / 1000).toStringAsFixed(1)} ms/batch');
    for (final String name in names.take(12)) {
      print('   ${(counts[name]! ~/ batches).toString().padLeft(9)} '
          '${(bytes[name]! ~/ batches).toString().padLeft(10)} B  $name');
    }
  }
  await service.dispose();
  await developer.Service.controlWebServer(enable: false);
}
