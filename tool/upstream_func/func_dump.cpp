// Prints what upstream asmjit computes for calling conventions, function
// signatures and frames (core/func.cpp, x86/x86func.cpp, arm/a64func.cpp):
// CallConv::init() of every calling convention id for every environment,
// FuncDetail::init() of a set of signatures and FuncFrame::init() +
// finalize() of a few frame setups. test/asmjit/upstream_func_test.dart
// computes the same text with the port and compares it with
// test/data/upstream_func.txt (the output of this program).
//
//   tool/upstream_func/build.sh <asmjit-src> <build-dir>
//
// Every line is self-contained; values are printed as numbers (the
// upstream enum values: TypeId, RegType, CallConvId, CallConvStrategy,
// CallConvFlags, FuncAttributes, Error).

#include <asmjit/core.h>

#include <stdio.h>
#include <string.h>

using namespace asmjit;

struct Env {
  const char* name;
  Arch arch;
  Platform platform;
  PlatformABI abi;
};

static const Env kEnvs[] = {
  { "x86-linux" , Arch::kX86    , Platform::kLinux  , PlatformABI::kGNU    },
  { "x86-win"   , Arch::kX86    , Platform::kWindows, PlatformABI::kMSVC   },
  { "x64-sysv"  , Arch::kX64    , Platform::kLinux  , PlatformABI::kGNU    },
  { "x64-win"   , Arch::kX64    , Platform::kWindows, PlatformABI::kMSVC   },
  { "a64-linux" , Arch::kAArch64, Platform::kLinux  , PlatformABI::kGNU    },
  { "a64-apple" , Arch::kAArch64, Platform::kOSX    , PlatformABI::kDarwin },
  { "a64-win"   , Arch::kAArch64, Platform::kWindows, PlatformABI::kMSVC   }
};

static const CallConvId kCallConvs[] = {
  CallConvId::kCDecl, CallConvId::kStdCall, CallConvId::kFastCall, CallConvId::kVectorCall,
  CallConvId::kThisCall, CallConvId::kRegParm1, CallConvId::kRegParm2, CallConvId::kRegParm3,
  CallConvId::kLightCall2, CallConvId::kLightCall3, CallConvId::kLightCall4,
  CallConvId::kSoftFloat, CallConvId::kHardFloat, CallConvId::kX64SystemV, CallConvId::kX64Windows
};

// A signature: the return type, the arguments (terminated by kVoid) and the
// index of the first variadic argument (kNoVarArgs if none).
struct Sig {
  TypeId ret;
  TypeId args[16];
  uint32_t va_index;
};

#define T(x) TypeId::k##x
static const uint32_t kNoVa = FuncSignature::kNoVarArgs;

static const Sig kSigs[] = {
  { T(Void)   , { T(Void) }, kNoVa },
  { T(Int32)  , { T(Int32), T(Int32), T(Int32), T(Void) }, kNoVa },
  { T(Int8)   , { T(Int8), T(UInt8), T(Int16), T(UInt16), T(Void) }, kNoVa },
  { T(UInt64) , { T(Int64), T(UInt64), T(Int32), T(Void) }, kNoVa },
  { T(IntPtr) , { T(UIntPtr), T(IntPtr), T(UIntPtr), T(IntPtr), T(UIntPtr), T(IntPtr), T(UIntPtr), T(IntPtr), T(UIntPtr), T(IntPtr), T(Void) }, kNoVa },
  { T(Float32), { T(Float32), T(Float32), T(Void) }, kNoVa },
  { T(Float64), { T(Float64), T(Int32), T(Float64), T(Int32), T(Float64), T(Void) }, kNoVa },
  { T(Float64), { T(Float64), T(Float64), T(Float64), T(Float64), T(Float64), T(Float64), T(Float64), T(Float64), T(Float64), T(Float64), T(Void) }, kNoVa },
  { T(Float32), { T(Int32), T(Float32), T(Int64), T(Float64), T(Int8), T(Float32), T(UInt16), T(Float64), T(Int32), T(Float32), T(Void) }, kNoVa },
  { T(Int32)  , { T(UIntPtr), T(Int32), T(Int32), T(Int32), T(Int32), T(Void) }, 1 },
  { T(Float64), { T(UIntPtr), T(Float64), T(Float64), T(Float64), T(Float64), T(Void) }, 1 },
  { T(Int32)  , { T(UIntPtr), T(Int32), T(Float64), T(Int64), T(Float32), T(Void) }, 2 },
  { T(Void)   , { T(UIntPtr), T(Void) }, 1 },
  { T(Int32x4), { T(Int32x4), T(Int32x4), T(Void) }, kNoVa },
  { T(Float32x4), { T(Float32x4), T(Float64x2), T(Int32x4), T(Float32x4), T(Float64x2), T(Void) }, kNoVa },
  { T(Int32x8), { T(Int32x8), T(UIntPtr), T(Float32x8), T(Void) }, kNoVa },
  { T(Float32x16), { T(Int32x16), T(Float64x8), T(Void) }, kNoVa },
  { T(Int32x4), { T(Int32), T(Int32x4), T(Float64), T(Int32x4), T(Void) }, 1 },
  { T(Mmx64)  , { T(Mmx64), T(Mmx32), T(Int32), T(Mmx64), T(Mmx64), T(Void) }, kNoVa },
  { T(Mask64) , { T(Mask8), T(Mask16), T(Mask32), T(Mask64), T(Void) }, kNoVa },
  { T(Float80), { T(Float80), T(Void) }, kNoVa },
  { T(Int64)  , { T(Int16), T(Int64), T(Int8), T(Int64), T(Float32), T(Int64), T(Void) }, kNoVa },
  { T(Int32x2), { T(Int32x2), T(Float32x2), T(Int32x1), T(Void) }, kNoVa }
};
#undef T

static void print_value(const FuncValue& v) {
  if (!v) {
    printf(" -");
    return;
  }
  printf(" t%u", unsigned(v.type_id()));
  if (v.is_reg())
    printf(":r%u.%u", unsigned(v.reg_type()), v.reg_id());
  if (v.is_stack())
    printf(":s%d", v.stack_offset());
  if (v.is_indirect())
    printf(":i");
}

static void print_masks(const char* name, uint32_t a, uint32_t b, uint32_t c, uint32_t d) {
  printf(" %s=%X,%X,%X,%X", name, a, b, c, d);
}

static void print_call_conv(const CallConv& cc) {
  printf(" id=%u strategy=%u flags=%X red=%u spill=%u nat=%u",
         unsigned(cc.id()), unsigned(cc.strategy()), unsigned(cc.flags()),
         cc.red_zone_size(), cc.spill_zone_size(), cc.natural_stack_alignment());
  for (uint32_t g = 0; g < Globals::kNumVirtGroups; g++) {
    RegGroup group = RegGroup(g);
    printf(" g%u=%u/%u/", g, cc.save_restore_reg_size(group), cc.save_restore_alignment(group));
    const uint8_t* order = cc.passed_order(group);
    bool first = true;
    for (uint32_t i = 0; i < CallConv::kMaxRegArgsPerGroup; i++) {
      if (order[i] == Reg::kIdBad)
        continue;
      printf(first ? "%u" : ".%u", order[i]);
      first = false;
    }
    printf("/%X/%X", cc.passed_regs(group), cc.preserved_regs(group));
  }
}

static void print_frame(const char* name, const FuncFrame& f) {
  printf("  %s attr=%X sp=%u sa=%u red=%u spill=%u nat=%u mindyn=%u callal=%u localal=%u finalal=%u cleanup=%u"
         " call=%u local=%u final=%u localoff=%u da=%u saoffsp=%u saoffsa=%u adj=%u",
         name, unsigned(f.attributes()), unsigned(f._sp_reg_id), f.sa_reg_id(), f.red_zone_size(), f.spill_zone_size(),
         f.natural_stack_alignment(), f.min_dynamic_alignment(), f.call_stack_alignment(),
         f.local_stack_alignment(), f.final_stack_alignment(), f.callee_stack_cleanup(),
         f.call_stack_size(), f.local_stack_size(), f.final_stack_size(), f.local_stack_offset(),
         f.da_offset(), f.sa_offset_from_sp(), f.sa_offset_from_sa(), f.stack_adjustment());
  print_masks("dirty", f.dirty_regs(RegGroup(0)), f.dirty_regs(RegGroup(1)), f.dirty_regs(RegGroup(2)), f.dirty_regs(RegGroup(3)));
  print_masks("preserved", f.preserved_regs(RegGroup(0)), f.preserved_regs(RegGroup(1)), f.preserved_regs(RegGroup(2)), f.preserved_regs(RegGroup(3)));
  print_masks("unavailable", f.unavailable_regs(RegGroup(0)), f.unavailable_regs(RegGroup(1)), f.unavailable_regs(RegGroup(2)), f.unavailable_regs(RegGroup(3)));
  printf(" srsize=%u,%u,%u,%u sralign=%u,%u,%u,%u pushpop=%u@%u extra=%u@%u\n",
         f.save_restore_reg_size(RegGroup(0)), f.save_restore_reg_size(RegGroup(1)),
         f.save_restore_reg_size(RegGroup(2)), f.save_restore_reg_size(RegGroup(3)),
         f.save_restore_alignment(RegGroup(0)), f.save_restore_alignment(RegGroup(1)),
         f.save_restore_alignment(RegGroup(2)), f.save_restore_alignment(RegGroup(3)),
         f.push_pop_save_size(), f.push_pop_save_offset(), f.extra_reg_save_size(), f.extra_reg_save_offset());
}

// The frame setups: 0 = as initialized, 1 = all preserved GP and vector
// registers dirty with local and call stack, 2 = preserved frame pointer,
// AVX, a 64-byte aligned local stack and vararg attributes.
static void setup_frame(FuncFrame& frame, uint32_t setup) {
  switch (setup) {
    case 1:
      frame.add_dirty_regs(RegGroup::kGp, frame.preserved_regs(RegGroup::kGp));
      frame.add_dirty_regs(RegGroup::kVec, frame.preserved_regs(RegGroup::kVec));
      frame.set_local_stack_size(40);
      frame.set_local_stack_alignment(16);
      frame.set_call_stack_size(24);
      break;
    case 2:
      frame.set_preserved_fp();
      frame.set_avx_enabled();
      frame.set_avx_cleanup();
      frame.add_dirty_regs(RegGroup::kGp, frame.preserved_regs(RegGroup::kGp) & 0x0Fu);
      frame.set_local_stack_size(100);
      frame.set_local_stack_alignment(64);
      frame.set_call_stack_size(8);
      frame.set_call_stack_alignment(32);
      frame.add_attributes(FuncAttributes::kHasFuncCalls);
      break;
    default:
      break;
  }
}

int main() {
  for (const Env& e : kEnvs) {
    Environment env(e.arch, SubArch::kUnknown, Vendor::kUnknown, e.platform, e.abi);

    for (CallConvId ccid : kCallConvs) {
      CallConv cc;
      Error err = cc.init(ccid, env);
      printf("cc %s %u err=%u", e.name, unsigned(ccid), unsigned(err));
      if (err == Error::kOk)
        print_call_conv(cc);
      printf("\n");
      if (err != Error::kOk)
        continue;

      for (uint32_t s = 0; s < sizeof(kSigs) / sizeof(kSigs[0]); s++) {
        const Sig& sig = kSigs[s];
        FuncSignature signature(ccid, sig.va_index, sig.ret);
        for (uint32_t i = 0; sig.args[i] != TypeId::kVoid; i++)
          signature.add_arg(sig.args[i]);

        FuncDetail fd;
        err = fd.init(signature, env);
        printf("fd %s %u %u err=%u", e.name, unsigned(ccid), s, unsigned(err));
        if (err != Error::kOk) {
          printf("\n");
          continue;
        }

        printf(" ret");
        for (uint32_t v = 0; v < Globals::kMaxValuePack; v++)
          print_value(fd.ret(v));
        for (uint32_t a = 0; a < fd.arg_count(); a++) {
          printf(" | a%u", a);
          for (uint32_t v = 0; v < Globals::kMaxValuePack; v++)
            print_value(fd.arg(a, v));
        }
        printf(" | stack=%u va=%u", fd.arg_stack_size(), fd.va_index());
        print_masks("used", fd.used_regs(RegGroup(0)), fd.used_regs(RegGroup(1)), fd.used_regs(RegGroup(2)), fd.used_regs(RegGroup(3)));
        printf(" ccid=%u ccflags=%X\n", unsigned(fd.call_conv().id()), unsigned(fd.call_conv().flags()));

        // The frames of a few signatures (the frame depends on the stack
        // arguments, the used registers and the calling convention).
        if (!(s == 0 || s == 1 || s == 6 || s == 9 || s == 13 || s == 21))
          continue;

        for (uint32_t setup = 0; setup < 3; setup++) {
          FuncFrame frame;
          err = frame.init(fd);
          if (err == Error::kOk) {
            setup_frame(frame, setup);
            err = frame.finalize();
          }
          char name[16];
          snprintf(name, sizeof(name), "frame%u", setup);
          if (err != Error::kOk) {
            printf("  %s err=%u\n", name, unsigned(err));
            continue;
          }
          print_frame(name, frame);
        }
      }
    }
  }
  return 0;
}
