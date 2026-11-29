// Port of upstream asmjit-testing/tests/asmjit_test_environment.cpp: prints
// the build options, the CPU, and checks the virtual memory and JitRuntime
// of the environment where it runs (RWX allocation, flipping RW <-> RX,
// MAP_JIT, dual mapping, large pages), executing an empty function in each
// kind of memory. Used by tool/asmjit_test_environment.dart (which prints
// the report as upstream) and test/asmjit/upstream_test_environment_test.dart
// (which checks that every step succeeds).
import 'dart:ffi';

import 'package:asmjit/asmjit.dart';

import 'asmjit_testing_commons.dart';

typedef _VoidFuncNative = Void Function();
typedef _VoidFunc = void Function();

/// The output of the program and the steps that did not succeed.
class TestEnvironmentReport {
  final StringBuffer out = StringBuffer();
  final List<String> failures = [];
}

/// `TEST_ENVIRONMENT_HAS_JIT`: the host has a backend.
final bool testEnvironmentHasJit =
    Arch.host == Arch.x86 || Arch.host == Arch.x64 || Arch.host == Arch.aarch64;

String _stringifyBool(bool b) => b ? 'true' : 'false';

String _stringifyResult(AsmJitError err) =>
    err == AsmJitError.ok ? 'success' : errorAsString(err);

String _hexPtr(Pointer<Void> p) => '0x${p.address.toRadixString(16)}';

/// `emit_void_function()`.
void _emitVoidFunction(CodeHolder code) {
  if (Arch.host == Arch.aarch64) {
    A64Assembler(code).ret(x30);
  } else {
    X86Assembler(code).ret();
  }
}

class _Program {
  final TestEnvironmentReport r;
  _Program(this.r);

  StringBuffer get out => r.out;

  void _check(String step, AsmJitError err) {
    if (err != AsmJitError.ok) r.failures.add('$step: ${errorAsString(err)}');
  }

  void printAppInfo() {
    out
      ..write('AsmJit Environment Test v${asmjitVersionString()} '
          '[Arch=${asmjitArchAsString(Arch.host)}] '
          '[Mode=${asmjitBuildType()}]\n\n')
      ..write('This application can be used to verify AsmJit build options '
          'and to verify the\n')
      ..write('environment where it runs. For example to check CPU extensions '
          'available, system\n')
      ..write('hardening (RWX restrictions), large page support, and virtual '
          'memory allocations.\n')
      ..write('\n');
  }

  /// `write_empty_function_at()`.
  int writeEmptyFunctionAt(Pointer<Void> ptr, int size) {
    out.write('  Write JIT code at addr  : ${_hexPtr(ptr)}\n');

    final code = CodeHolder(env: Environment.host());
    _emitVoidFunction(code);
    code.flatten();
    code.copyFlattenedData(ptr.cast<Uint8>().asTypedList(size));

    return code.codeSize;
  }

  /// `flush_instruction_cache()`.
  void flushInstructionCache(Pointer<Void> ptr, int size) {
    out.write('  Flush JIT code at addr  : ${_hexPtr(ptr)} [size=$size]\n');
    VirtMem.flushInstructionCache(ptr, size);
  }

  /// `invoke_void_function()`.
  void invokeVoidFunction(Pointer<Void> ptr) {
    out.write('  Invoke JIT code at addr : ${_hexPtr(ptr)}\n');

    ptr.cast<NativeFunction<_VoidFuncNative>>().asFunction<_VoidFunc>()();
  }

  /// `print_virt_mem_info_and_test_execution()`.
  void printVirtMemInfoAndTestExecution() {
    const kVMemAllocSize = 65536;
    const kVirtFuncOffset = 64;

    final largePageSize = VirtMem.largePageSize();
    final rti = VirtMem.hardenedRuntimeInfo();

    out
      ..write('Large/Huge Pages Info:\n')
      ..write('  Large pages supported   : '
          '${_stringifyBool(largePageSize != 0)}\n');
    if (largePageSize >= 1024 * 1024) {
      out.write('  Large page size         : '
          '${largePageSize ~/ (1024 * 1024)} MiB\n');
    } else if (largePageSize != 0) {
      out.write('  Large page size         : ${largePageSize ~/ 1024} KiB\n');
    }
    out
      ..write('\n')
      ..write('Hardened Environment Info:\n')
      ..write('  Hardening was detected  : '
          '${_stringifyBool(rti.hasFlag(HardenedRuntimeFlags.kEnabled))}\n')
      ..write('  MAP_JIT is available    : '
          '${_stringifyBool(rti.hasFlag(HardenedRuntimeFlags.kMapJit))}\n')
      ..write('  DualMapping is available: '
          '${_stringifyBool(rti.hasFlag(HardenedRuntimeFlags.kDualMapping))}\n')
      ..write('\n');

    if (!rti.hasFlag(HardenedRuntimeFlags.kEnabled)) {
      out.write('Virtual Memory Allocation (RWX):\n');

      var (result, ptr) = VirtMem.alloc(kVMemAllocSize, MemoryFlags.kAccessRWX);
      out.write('  Alloc virt memory (RWX) : ${_stringifyResult(result)}\n');
      _check('alloc RWX', result);

      if (result == AsmJitError.ok) {
        if (testEnvironmentHasJit) {
          final funcPtr =
              Pointer<Void>.fromAddress(ptr.address + kVirtFuncOffset);
          final funcSize =
              writeEmptyFunctionAt(funcPtr, kVMemAllocSize - kVirtFuncOffset);

          if (funcSize != 0) {
            flushInstructionCache(funcPtr, funcSize);
            invokeVoidFunction(funcPtr);
          }
        }

        result = VirtMem.release(ptr, kVMemAllocSize);
        out.write('  Release virt memory     : ${_stringifyResult(result)}\n');
        _check('release RWX', result);
      }

      out.write('\n');
    }

    {
      out.write('Virtual Memory Allocation (RW - Flipping Permissions '
          'RW<->RX):\n');

      var (result, ptr) = VirtMem.alloc(kVMemAllocSize,
          MemoryFlags.kAccessRW | MemoryFlags.kMMapMaxAccessRWX);
      out.write('  Alloc virt memory (RW)  : ${_stringifyResult(result)} '
          '(allocation uses kMMapMaxAccessRWX)\n');
      _check('alloc RW', result);

      if (result == AsmJitError.ok) {
        final funcPtr =
            Pointer<Void>.fromAddress(ptr.address + kVirtFuncOffset);
        var funcSize = 0;
        if (testEnvironmentHasJit) {
          funcSize =
              writeEmptyFunctionAt(funcPtr, kVMemAllocSize - kVirtFuncOffset);
        }

        result = VirtMem.protect(ptr, kVMemAllocSize, MemoryFlags.kAccessRX);
        out.write('  Protect virt memory (RX): ${_stringifyResult(result)}\n');
        _check('protect RX', result);

        if (testEnvironmentHasJit && funcSize != 0) {
          flushInstructionCache(funcPtr, funcSize);
          invokeVoidFunction(funcPtr);
        }

        result = VirtMem.protect(ptr, kVMemAllocSize, MemoryFlags.kAccessRW);
        out.write('  Protect virt memory (RW): ${_stringifyResult(result)}\n');
        _check('protect RW', result);

        result = VirtMem.release(ptr, kVMemAllocSize);
        out.write('  Release virt memory (RW): ${_stringifyResult(result)}\n');
        _check('release RW', result);
      }

      out.write('\n');
    }

    if (rti.hasFlag(HardenedRuntimeFlags.kMapJit)) {
      out.write('Virtual Memory Allocation (MAP_JIT):\n');

      var (result, ptr) = VirtMem.alloc(kVMemAllocSize,
          MemoryFlags.kAccessRWX | MemoryFlags.kMMapEnableMapJit);
      out.write('  Alloc virt mem (RWX)    : ${_stringifyResult(result)} '
          '(allocation uses kMMapEnableMapJit)\n');
      _check('alloc MAP_JIT', result);

      if (result == AsmJitError.ok) {
        out.write('  Protect JIT Memory (RW) : (per-thread protection)\n');
        VirtMem.protectJitMemory(ProtectJitAccess.readWrite);

        final funcPtr =
            Pointer<Void>.fromAddress(ptr.address + kVirtFuncOffset);
        var funcSize = 0;
        if (testEnvironmentHasJit) {
          funcSize =
              writeEmptyFunctionAt(funcPtr, kVMemAllocSize - kVirtFuncOffset);
        }

        out.write('  Protect JIT Memory (RX) : (per-thread protection)\n');
        VirtMem.protectJitMemory(ProtectJitAccess.readExecute);

        if (testEnvironmentHasJit && funcSize != 0) {
          flushInstructionCache(funcPtr, funcSize);
          invokeVoidFunction(funcPtr);
        }

        result = VirtMem.release(ptr, kVMemAllocSize);
        out.write('  Release virt memory     : ${_stringifyResult(result)}\n');
        _check('release MAP_JIT', result);
      }

      out.write('\n');
    }

    if (rti.hasFlag(HardenedRuntimeFlags.kDualMapping)) {
      out.write('Virtual Memory Allocation (Dual Mapping):\n');

      final dm = DualMapping();
      var result =
          VirtMem.allocDualMapping(dm, kVMemAllocSize, MemoryFlags.kAccessRWX);
      out.write('  Alloc dual mem (RW+RX)  : ${_stringifyResult(result)}\n');
      _check('alloc dual mapping', result);

      if (result == AsmJitError.ok) {
        if (testEnvironmentHasJit) {
          final funcSize = writeEmptyFunctionAt(
              Pointer<Void>.fromAddress(dm.rw.address + kVirtFuncOffset),
              kVMemAllocSize - kVirtFuncOffset);
          if (funcSize != 0) {
            final rx =
                Pointer<Void>.fromAddress(dm.rx.address + kVirtFuncOffset);
            flushInstructionCache(rx, funcSize);
            invokeVoidFunction(rx);
          }
        }

        result = VirtMem.releaseDualMapping(dm, kVMemAllocSize);
        out.write('  Release dual mem (RW+RX): ${_stringifyResult(result)}\n');
        _check('release dual mapping', result);
      }

      out.write('\n');
    }
  }

  /// `print_jit_runtime_info_and_test_execution_with_params()`.
  void printJitRuntimeInfoAndTestExecutionWithParams(
      JitAllocatorCreateParams? params, String paramsName) {
    out.write('JitRuntime ($paramsName):\n');

    final rt = JitRuntime(allocatorParams: params);
    final code = CodeHolder(env: rt.environment);
    out.write('  CodeHolder init result  : '
        '${_stringifyResult(AsmJitError.ok)}\n');

    _emitVoidFunction(code);

    JitFunction? fn;
    var result = AsmJitError.ok;
    try {
      fn = rt.add(code);
    } on AsmJitException catch (e) {
      result = e.code;
    }
    out.write('  Runtime.add() result    : ${_stringifyResult(result)}\n');
    _check('JitRuntime($paramsName).add()', result);

    if (fn != null) {
      invokeVoidFunction(fn.pointer);

      try {
        rt.release(fn);
      } on AsmJitException catch (e) {
        result = e.code;
      }
      out.write('  Runtime.release() result: ${_stringifyResult(result)}\n');
      _check('JitRuntime($paramsName).release()', result);
    }

    rt.dispose();
    out.write('\n');
  }

  /// `print_jit_runtime_info_and_test_execution()`.
  void printJitRuntimeInfoAndTestExecution() {
    printJitRuntimeInfoAndTestExecutionWithParams(null, '<no params>');

    if (VirtMem.largePageSize() != 0) {
      final p =
          JitAllocatorCreateParams(options: JitAllocatorOptions.kUseLargePages);
      printJitRuntimeInfoAndTestExecutionWithParams(p, 'large pages');
    }
  }
}

/// `main()` of asmjit_test_environment.cpp.
TestEnvironmentReport runTestEnvironment() {
  final r = TestEnvironmentReport();
  final p = _Program(r)..printAppInfo();
  printBuildOptions(r.out);
  printCpuInfo(r.out);

  p.printVirtMemInfoAndTestExecution();

  if (testEnvironmentHasJit) p.printJitRuntimeInfoAndTestExecution();
  return r;
}
