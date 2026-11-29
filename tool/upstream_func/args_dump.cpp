// Prints what upstream asmjit emits to shuffle function arguments
// (FuncArgsContext + EmitHelper::emit_args_assignment(), core/emithelper.cpp,
// x86/x86emithelper.cpp, arm/a64emithelper.cpp) for many signatures and
// argument assignments: random and edge-case signatures, calling
// conventions, frames and assignments of the arguments to registers (the
// same, permuted, random, with sign/zero extension, of another group) and to
// the stack. test/asmjit/upstream_args_test.dart parses the description of
// every case, does the same with the port and compares the text with
// test/data/upstream_args.txt (the output of this program).
//
//   tool/upstream_func/build.sh <asmjit-src> <build-dir>
//
// A case is printed as
//
//   === <n> <env> cc=<call-conv-id> ret=<type-id> args=<type-id>,... va=<va-index>
//   frame fp=<0|1> avx=<0|1> lsize=<n> lalign=<n> csize=<n> dirty=<gp>,<vec> sa=<id>
//   assign <arg>.<value>=r<reg-type>.<id>:t<type-id> | <arg>.<value>=s<offset>:t<type-id> ...
//
// followed by the Assembler's log of emit_prolog() and
// emit_args_assignment(), `err <step> <error>` when a step fails
// (FuncDetail::init(), FuncArgsAssignment::update_func_frame(),
// FuncFrame::finalize(), emit_prolog(), emit_args_assignment()) and the
// code bytes (`code <hex>`). Values are upstream enum values (TypeId,
// RegType, CallConvId, Error).
//
// Upstream bugs found by this program (see the comments below):
// x86::EmitHelper::emit_arg_move() moves vectors with the register types of
// RegUtils::signature_of_vec_by_size(), undefined for 16 bytes or more
// (cases that would use it are not generated); emit_args_assignment() loops
// forever on AArch64 when the register FuncArgsContext picks for the stack
// arguments (dynamic alignment without a frame pointer) is the destination
// of another argument (`err loop`). The port fixes the loop and the x86
// scalar float moves and conversions (tool/upstream_repro/func_args_bugs.cpp);
// build.sh also builds this program against upstream with those fixes
// (deviations.patch) and records the cases that change in
// test/data/upstream_args_deviations.txt.

#include <asmjit/core.h>
#include <asmjit/x86.h>
#include <asmjit/a64.h>

#include <asmjit-testing/commons/random.h>

#include <stdio.h>
#include <string.h>

#include <memory>
#include <vector>

using namespace asmjit;

// The number of log lines after which a case is considered to never end:
// upstream's emit_args_assignment() can loop forever (on AArch64, which has
// no register swap, a value whose destination holds the stack arguments
// register, which never moves, goes from scratch register to scratch
// register), so the logger ends the case after these lines (a jump out of
// the logger, `err loop`).
static constexpr uint32_t kMaxLogLines = 200;

#include <setjmp.h>
static jmp_buf loop_jmp;

class LimitLogger : public StringLogger {
public:
  uint32_t _lines = 0;

  Error _log(const char* data, size_t size = SIZE_MAX) noexcept override {
    if (size == SIZE_MAX)
      size = strlen(data);
    for (size_t i = 0; i < size; i++)
      _lines += data[i] == '\n';
    Error err = StringLogger::_log(data, size);
    if (_lines >= kMaxLogLines)
      longjmp(loop_jmp, 1);
    return err;
  }
};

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
  { "a64-apple" , Arch::kAArch64, Platform::kOSX    , PlatformABI::kDarwin }
};

static const CallConvId kX86CallConvs[] = {
  CallConvId::kCDecl, CallConvId::kStdCall, CallConvId::kFastCall, CallConvId::kVectorCall,
  CallConvId::kThisCall, CallConvId::kRegParm1, CallConvId::kRegParm2, CallConvId::kRegParm3,
  CallConvId::kLightCall2, CallConvId::kLightCall3, CallConvId::kLightCall4
};

static const CallConvId kX64CallConvs[] = {
  CallConvId::kCDecl, CallConvId::kX64SystemV, CallConvId::kX64Windows, CallConvId::kVectorCall,
  CallConvId::kLightCall2, CallConvId::kLightCall3, CallConvId::kLightCall4
};

static const TypeId kIntTypes[] = {
  TypeId::kInt8, TypeId::kUInt8, TypeId::kInt16, TypeId::kUInt16, TypeId::kInt32, TypeId::kUInt32,
  TypeId::kInt64, TypeId::kUInt64, TypeId::kIntPtr, TypeId::kUIntPtr
};

static const TypeId kFloatTypes[] = { TypeId::kFloat32, TypeId::kFloat64 };
static const TypeId kVec128Types[] = { TypeId::kInt32x4, TypeId::kFloat32x4, TypeId::kFloat64x2, TypeId::kUInt8x16 };
static const TypeId kVec256Types[] = { TypeId::kInt32x8, TypeId::kFloat64x4 };

template<typename T, size_t N>
static T pick(TestUtils::Random& rnd, const T (&array)[N]) {
  return array[rnd.next_uint32() % N];
}

static uint32_t rand_n(TestUtils::Random& rnd, uint32_t n) { return rnd.next_uint32() % n; }

struct Sig {
  CallConvId cc;
  TypeId ret;
  std::vector<TypeId> args;
  uint32_t va;
};

struct FrameSetup {
  bool fp = false;
  bool avx = false;
  uint32_t local_size = 0;
  uint32_t local_align = 0;
  uint32_t call_size = 0;
  uint32_t dirty_gp = 0;
  uint32_t dirty_vec = 0;
  uint32_t sa = Reg::kIdBad;
};

struct Assign {
  uint32_t arg;
  uint32_t value;
  bool stack;
  RegType reg_type;
  uint32_t id;      // Register id or stack offset.
  TypeId type_id;
};

static TypeId random_arg_type(TestUtils::Random& rnd, Arch arch) {
  uint32_t r = rand_n(rnd, 20);
  if (r < 10)
    return pick(rnd, kIntTypes);
  if (r < 15)
    return pick(rnd, kFloatTypes);
  if (r < 18)
    return pick(rnd, kVec128Types);
  if (r < 19 && arch != Arch::kAArch64)
    return pick(rnd, kVec256Types);
  if (arch == Arch::kX86)
    return TypeId::kMmx64;
  return TypeId::kInt32;
}

static Sig random_sig(TestUtils::Random& rnd, const Env& e) {
  Sig sig;
  if (e.arch == Arch::kX86)
    sig.cc = pick(rnd, kX86CallConvs);
  else if (e.arch == Arch::kX64)
    sig.cc = pick(rnd, kX64CallConvs);
  else
    sig.cc = CallConvId::kCDecl;

  uint32_t r = rand_n(rnd, 8);
  sig.ret = r == 0 ? TypeId::kVoid : random_arg_type(rnd, e.arch);

  uint32_t count = rand_n(rnd, 4) == 0 ? rand_n(rnd, 13) : rand_n(rnd, 7);
  for (uint32_t i = 0; i < count; i++)
    sig.args.push_back(random_arg_type(rnd, e.arch));

  sig.va = FuncSignature::kNoVarArgs;
  if (count && rand_n(rnd, 8) == 0)
    sig.va = rand_n(rnd, count + 1);
  return sig;
}

// The registers the assignment may use (RAConstraints::init()).
static uint32_t available_regs(Arch arch, RegGroup group) {
  if (arch == Arch::kAArch64)
    return group == RegGroup::kGp ? 0xFFFFFFFFu & ~((1u << 18) | (1u << 31)) : 0xFFFFFFFFu;
  uint32_t n = arch == Arch::kX86 ? 8 : 16;
  uint32_t mask = (1u << n) - 1u;
  if (group == RegGroup::kGp)
    return mask & ~(1u << 4);
  if (group == RegGroup::kX86_MM)
    return 0xFFu;
  return mask;
}

static uint32_t random_reg_from(TestUtils::Random& rnd, uint32_t mask) {
  uint32_t n = Support::popcnt(mask);
  uint32_t k = rand_n(rnd, n);
  for (uint32_t id = 0; id < 32; id++) {
    if (mask & (1u << id)) {
      if (k-- == 0)
        return id;
    }
  }
  return 0;
}

// A destination register type (and type id) of `group` for a value of
// `src_type`.
static void random_dst_reg(TestUtils::Random& rnd, Arch arch, RegGroup group, TypeId src_type, bool change_type,
                           RegType& reg_type, TypeId& type_id) {
  type_id = TypeId::kVoid;
  uint32_t src_size = TypeUtils::size_of(src_type);

  if (group == RegGroup::kGp) {
    bool gp64 = arch != Arch::kX86 && (src_size == 8 || rand_n(rnd, 3) == 0);
    reg_type = gp64 ? RegType::kGp64 : RegType::kGp32;
    if (change_type) {
      static const TypeId kGp32Types[] = { TypeId::kInt8, TypeId::kUInt8, TypeId::kInt16, TypeId::kUInt16, TypeId::kInt32, TypeId::kUInt32 };
      static const TypeId kGp64Types[] = { TypeId::kInt8, TypeId::kUInt8, TypeId::kInt16, TypeId::kUInt16, TypeId::kInt32, TypeId::kUInt32, TypeId::kInt64, TypeId::kUInt64 };
      type_id = gp64 ? pick(rnd, kGp64Types) : pick(rnd, kGp32Types);
    }
    else if (rand_n(rnd, 2)) {
      type_id = src_type;
    }
    return;
  }

  if (group == RegGroup::kX86_MM) {
    reg_type = RegType::kX86_Mm;
    return;
  }

  // Vector registers.
  if (arch == Arch::kAArch64) {
    if (src_size <= 4)
      reg_type = rand_n(rnd, 2) ? RegType::kVec32 : RegType::kVec128;
    else if (src_size <= 8)
      reg_type = rand_n(rnd, 2) ? RegType::kVec64 : RegType::kVec128;
    else
      reg_type = RegType::kVec128;
  }
  else {
    // A YMM destination of a smaller value is moved by emit_arg_move()
    // with a 32-byte type (see `vec_size_ub` in run_case()).
    reg_type = src_size > 16 ? RegType::kVec256 : RegType::kVec128;
  }

  // Scalar float types (TypeId::kFloat32/kFloat64) are not vector types:
  // x86::EmitHelper::emit_arg_move() fails (kInvalidState) to load them
  // into a vector register, so they are only a part of the cases.
  static const TypeId kVecScalarTypes[] = { TypeId::kFloat32x1, TypeId::kFloat64x1, TypeId::kFloat32, TypeId::kFloat64 };
  if (change_type) {
    type_id = src_size <= 8 ? pick(rnd, kVecScalarTypes) : src_type;
  }
  else if (arch != Arch::kAArch64) {
    // Without a type, an x86 vector destination gets the type of its
    // register (16 bytes or more), and a value moved through a scratch
    // register (a cycle of moves) is then moved again with that size, see
    // `vec_size_ub` in run_case(); so x86 vector destinations get the size
    // of the value.
    if (rand_n(rnd, 8) == 0)
      type_id = src_type;
    else
      type_id = src_size <= 4 ? TypeId::kFloat32x1 : src_size <= 8 ? TypeId::kFloat64x1 : src_type;
  }
  else if (rand_n(rnd, 4) == 0) {
    type_id = src_type;
  }
}

static void print_case_header(uint32_t n, const Env& e, const Sig& sig) {
  printf("=== %u %s cc=%u ret=%u args=", n, e.name, unsigned(sig.cc), unsigned(sig.ret));
  for (size_t i = 0; i < sig.args.size(); i++)
    printf(i ? ",%u" : "%u", unsigned(sig.args[i]));
  printf(" va=%u\n", sig.va);
  fflush(stdout);
}

static void run_case(uint32_t n, const Env& e, const Sig& sig, TestUtils::Random& rnd, uint32_t strategy) {
  Environment env(e.arch, SubArch::kUnknown, Vendor::kUnknown, e.platform, e.abi);
  print_case_header(n, e, sig);

  FuncSignature signature(sig.cc, sig.va, sig.ret);
  for (TypeId t : sig.args)
    signature.add_arg(t);

  FuncDetail fd;
  Error err = fd.init(signature, env);
  if (err != Error::kOk) {
    printf("err detail %u\n", unsigned(err));
    return;
  }

  FuncFrame frame;
  err = frame.init(fd);
  if (err != Error::kOk) {
    printf("err frame %u\n", unsigned(err));
    return;
  }

  // Frame setup.
  FrameSetup fs;
  fs.fp = rand_n(rnd, 3) == 0;
  fs.avx = e.arch != Arch::kAArch64 && rand_n(rnd, 2) == 0;
  if (rand_n(rnd, 4) == 0) {
    fs.local_size = 16u << rand_n(rnd, 3);
    fs.local_align = 16u << rand_n(rnd, 3);
  }
  if (rand_n(rnd, 4) == 0)
    fs.call_size = 8u * (1 + rand_n(rnd, 4));
  if (rand_n(rnd, 2) == 0) {
    fs.dirty_gp = rnd.next_uint32() & frame.preserved_regs(RegGroup::kGp) & available_regs(e.arch, RegGroup::kGp);
    fs.dirty_vec = rnd.next_uint32() & frame.preserved_regs(RegGroup::kVec);
  }

  // Assignment.
  std::vector<Assign> assigns;
  uint32_t used[Globals::kNumVirtGroups] {};

  // The source registers of every group (for permutations).
  std::vector<uint32_t> src_regs[Globals::kNumVirtGroups];
  for (uint32_t a = 0; a < fd.arg_count(); a++) {
    for (uint32_t v = 0; v < Globals::kMaxValuePack; v++) {
      const FuncValue& src = fd.arg(a, v);
      if (!src.is_assigned())
        break;
      if (src.is_reg() && !src.is_indirect()) {
        uint32_t g = uint32_t(RegUtils::group_of(src.reg_type()));
        if (g < Globals::kNumVirtGroups)
          src_regs[g].push_back(src.reg_id());
      }
    }
  }
  // Shuffle the source registers of every group (Fisher-Yates); strategy 1
  // rotates them instead.
  for (uint32_t g = 0; g < Globals::kNumVirtGroups; g++) {
    std::vector<uint32_t>& r = src_regs[g];
    if (r.size() < 2)
      continue;
    if (strategy == 1) {
      uint32_t first = r[0];
      for (size_t i = 0; i + 1 < r.size(); i++)
        r[i] = r[i + 1];
      r[r.size() - 1] = first;
    }
    else {
      for (size_t i = r.size() - 1; i > 0; i--) {
        size_t j = rand_n(rnd, uint32_t(i + 1));
        uint32_t t = r[i]; r[i] = r[j]; r[j] = t;
      }
    }
  }
  uint32_t src_index[Globals::kNumVirtGroups] {};

  for (uint32_t a = 0; a < fd.arg_count(); a++) {
    for (uint32_t v = 0; v < Globals::kMaxValuePack; v++) {
      const FuncValue& src = fd.arg(a, v);
      if (!src.is_assigned())
        break;

      // Leave some arguments unassigned.
      if (rand_n(rnd, 7) == 0)
        continue;

      TypeId src_type = src.type_id();
      RegGroup group = RegGroup::kGp;
      if (src.is_reg())
        group = RegUtils::group_of(src.reg_type());
      else if (TypeUtils::is_float(src_type) || TypeUtils::is_vec(src_type))
        group = RegGroup::kVec;
      else if (TypeUtils::is_mmx(src_type))
        group = RegGroup::kX86_MM;

      Assign as {};
      as.arg = a;
      as.value = v;

      uint32_t kind = rand_n(rnd, 16);
      bool to_stack = strategy == 4 ? kind < 12 : kind == 0;

      if (src.is_indirect()) {
        // Upstream does not support indirect arguments: a few cases check
        // the error.
        if (rand_n(rnd, 4) != 0)
          continue;
      }

      // x86 vector moves of 16 bytes or more that pass through
      // x86::EmitHelper::emit_arg_move() (register to register and stack to
      // register or stack) use `RegUtils::signature_of_vec_by_size()`, which
      // computes `ctz(0)` for these sizes (see main()): undefined, the
      // result depends on the build. Such vectors are only assigned where
      // they are or, from a register, to the stack (emit_reg_move()).
      bool vec_size_ub = e.arch != Arch::kAArch64 && group == RegGroup::kVec &&
                         TypeUtils::size_of(src_type) >= 16;
      if (vec_size_ub && !src.is_reg())
        continue;

      if (to_stack) {
        uint32_t slot = 4u;
        if (e.arch != Arch::kX86 || TypeUtils::size_of(src_type) > 4)
          slot = 8u;
        as.stack = true;
        as.id = slot * rand_n(rnd, 12);
        as.type_id = rand_n(rnd, 2) ? TypeId::kVoid : src_type;
        assigns.push_back(as);
        continue;
      }

      // Rarely a register of another group (conversion is not supported).
      if (kind == 1 && rand_n(rnd, 4) == 0)
        group = group == RegGroup::kGp ? RegGroup::kVec : RegGroup::kGp;

      uint32_t g = uint32_t(group);
      uint32_t avail = available_regs(e.arch, group) & ~used[g];
      if (fs.fp && group == RegGroup::kGp && rand_n(rnd, 8) != 0)
        avail &= ~(1u << (e.arch == Arch::kAArch64 ? 29 : 5));
      if (!avail)
        continue;

      uint32_t id;
      if (vec_size_ub) {
        if (!(avail & (1u << src.reg_id())))
          continue;
        id = src.reg_id();
      }
      else if (strategy == 0 && src.is_reg() && RegUtils::group_of(src.reg_type()) == group) {
        // Identity: where it is (may need an extension).
        id = src.reg_id();
      }
      else if (strategy <= 2 && src_index[g] < src_regs[g].size() && src.is_reg() &&
               RegUtils::group_of(src.reg_type()) == group) {
        // A permutation of the source registers.
        id = src_regs[g][src_index[g]++];
      }
      else {
        id = random_reg_from(rnd, avail);
      }

      // Rarely an overlapping or an unavailable register.
      if (!vec_size_ub && rand_n(rnd, 40) == 0)
        id = rand_n(rnd, e.arch == Arch::kAArch64 ? 32 : e.arch == Arch::kX86 ? 8 : 16);

      used[g] |= 1u << id;

      as.stack = false;
      as.id = id;
      random_dst_reg(rnd, e.arch, group, src_type, strategy == 3 || kind == 2, as.reg_type, as.type_id);
      assigns.push_back(as);
    }
  }

  if (rand_n(rnd, 6) == 0 && fs.local_align > 16)
    fs.sa = random_reg_from(rnd, available_regs(e.arch, RegGroup::kGp) & ~used[0]);

  printf("frame fp=%u avx=%u lsize=%u lalign=%u csize=%u dirty=%X,%X sa=%u\n",
         unsigned(fs.fp), unsigned(fs.avx), fs.local_size, fs.local_align, fs.call_size, fs.dirty_gp,
         fs.dirty_vec, fs.sa);
  printf("assign");
  for (const Assign& as : assigns) {
    if (as.stack)
      printf(" %u.%u=s%u:t%u", as.arg, as.value, as.id, unsigned(as.type_id));
    else
      printf(" %u.%u=r%u.%u:t%u", as.arg, as.value, unsigned(as.reg_type), as.id, unsigned(as.type_id));
  }
  printf("\n");
  fflush(stdout);

  if (fs.fp)
    frame.set_preserved_fp();
  if (fs.avx)
    frame.set_avx_enabled();
  if (fs.local_size)
    frame.set_local_stack_size(fs.local_size);
  if (fs.local_align)
    frame.set_local_stack_alignment(fs.local_align);
  if (fs.call_size)
    frame.set_call_stack_size(fs.call_size);
  frame.add_dirty_regs(RegGroup::kGp, fs.dirty_gp);
  frame.add_dirty_regs(RegGroup::kVec, fs.dirty_vec);

  FuncArgsAssignment args(&fd);
  if (fs.sa != Reg::kIdBad)
    args.set_sa_reg_id(fs.sa);
  for (const Assign& as : assigns) {
    if (as.stack)
      args.assign_stack_in_pack(as.arg, as.value, int32_t(as.id), as.type_id);
    else
      args.assign_reg_in_pack(as.arg, as.value, as.reg_type, as.id, as.type_id);
  }

  err = args.update_func_frame(frame);
  if (err != Error::kOk) {
    printf("err update %u\n", unsigned(err));
    return;
  }

  err = frame.finalize();
  if (err != Error::kOk) {
    printf("err finalize %u\n", unsigned(err));
    return;
  }

  CodeHolder code;
  LimitLogger logger;
  code.init(env);
  code.set_logger(&logger);

  std::unique_ptr<BaseEmitter> a;
  if (e.arch == Arch::kAArch64)
    a = std::make_unique<a64::Assembler>(&code);
  else
    a = std::make_unique<x86::Assembler>(&code);

  // The jump out of the logger skips only frames of the emitter (whose
  // locals are trivially destructible); the objects of this function are
  // destroyed when it returns.
  if (setjmp(loop_jmp) != 0) {
    printf("%s", logger.data());
    printf("err loop\n");
    return;
  }

  err = a->emit_prolog(frame);
  const char* step = "prolog";
  if (err == Error::kOk) {
    err = a->emit_args_assignment(frame, args);
    step = "args";
  }
  printf("%s", logger.data());
  if (err != Error::kOk)
    printf("err %s %u\n", step, unsigned(err));

  const CodeBuffer& buf = code.text_section()->buffer();
  printf("code ");
  for (size_t i = 0; i < buf.size(); i++)
    printf("%02X", buf.data()[i]);
  printf("\n");
}

int main(int argc, char* argv[]) {
  uint32_t count = argc >= 2 ? uint32_t(atoi(argv[1])) : 1000u;
  uint32_t n = 0;

  // The register types RegUtils::signature_of_vec_by_size() gives for 4
  // and 8 bytes: `ctz((size | 0x40) & 0x0F) - 4 + kVec128` is kVec32 and
  // kVec64, types x86 has no registers of; for 16, 32 and 64 bytes it is
  // `ctz(0)` (undefined: the result differs between builds, so it is not
  // printed). The port uses XMM, YMM and ZMM.
  printf("# signature_of_vec_by_size");
  for (uint32_t size = 4; size <= 8; size *= 2)
    printf(" %u:%u", size, unsigned(RegUtils::signature_of_vec_by_size(size).reg_type()));
  printf("\n");

  for (const Env& e : kEnvs) {
    TestUtils::Random rnd(0x5EED + uint32_t(e.arch) * 131u + uint32_t(e.platform));

    for (uint32_t i = 0; i < count; i++) {
      Sig sig = random_sig(rnd, e);
      // 0 = identity, 1 = rotation of the source registers, 2 = their
      // random permutation, 3 = random registers with other types, 4 = mostly
      // the stack, 5 = random registers.
      uint32_t strategy = i % 6u;
      run_case(n++, e, sig, rnd, strategy);
    }
  }
  return 0;
}
