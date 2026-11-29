/// Assembly parser.
///
/// Port of `asmtk::AsmParser` (asmtk/asmparser.h, asmparser.cpp): parses
/// x86/x86-64 assembly text and emits it to an x86 assembler through the
/// generic emitter path (instruction id looked up by name with
/// [InstAPI.stringToInstId], instruction options, extra register,
/// [InstAPI.validate] and `emit()`).
///
/// Upstream parses for any `BaseEmitter` of x86 (it casts it to
/// `x86::Emitter` for the string aliases); the port's x86 builder and
/// compiler do not share an emitter interface with the assembler, so the
/// port parses for an [X86Assembler].
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:asmjit/asmjit.dart';

import 'asmtokenizer.dart';
import 'parserutils.dart';

/// An operand written by an [UnknownSymbolHandler] (upstream `Operand*`):
/// `null` is a none operand, otherwise a register, an [Imm], a [Label] or a
/// memory operand.
final class AsmOperand {
  Object? value;

  AsmOperand([this.value]);

  /// `is_none()`.
  bool get isNone => value == null;

  /// `reset()`.
  void reset() => value = null;
}

/// `AsmParser::UnknownSymbolHandler`: called with a symbol that is not a
/// known label; it can set [out] to the operand the symbol stands for (a
/// register, an immediate...), otherwise the parser creates a label. An
/// error other than [AsmJitError.ok] terminates the parsing.
typedef UnknownSymbolHandler = AsmJitError Function(
    AsmParser parser, AsmOperand out, String name);

// `X86Directive`.
const int _kX86DirectiveAlign = 1;
const int _kX86DirectiveDB = 2;
const int _kX86DirectiveDW = 3;
const int _kX86DirectiveDD = 4;
const int _kX86DirectiveDQ = 5;

// `X86Alias`.
const int _kX86AliasStart = 0x00010000;

const int _kX86AliasInsb = _kX86AliasStart;
const int _kX86AliasInsd = _kX86AliasStart + 1;
const int _kX86AliasInsw = _kX86AliasStart + 2;

const int _kX86AliasOutsb = _kX86AliasStart + 3;
const int _kX86AliasOutsd = _kX86AliasStart + 4;
const int _kX86AliasOutsw = _kX86AliasStart + 5;

const int _kX86AliasCmpsb = _kX86AliasStart + 6;
const int _kX86AliasCmpsd = _kX86AliasStart + 7;
const int _kX86AliasCmpsq = _kX86AliasStart + 8;
const int _kX86AliasCmpsw = _kX86AliasStart + 9;

const int _kX86AliasMovsb = _kX86AliasStart + 10;
const int _kX86AliasMovsd = _kX86AliasStart + 11;
const int _kX86AliasMovsq = _kX86AliasStart + 12;
const int _kX86AliasMovsw = _kX86AliasStart + 13;

const int _kX86AliasLodsb = _kX86AliasStart + 14;
const int _kX86AliasLodsd = _kX86AliasStart + 15;
const int _kX86AliasLodsq = _kX86AliasStart + 16;
const int _kX86AliasLodsw = _kX86AliasStart + 17;

const int _kX86AliasScasb = _kX86AliasStart + 18;
const int _kX86AliasScasd = _kX86AliasStart + 19;
const int _kX86AliasScasq = _kX86AliasStart + 20;
const int _kX86AliasScasw = _kX86AliasStart + 21;

const int _kX86AliasStosb = _kX86AliasStart + 22;
const int _kX86AliasStosd = _kX86AliasStart + 23;
const int _kX86AliasStosq = _kX86AliasStart + 24;
const int _kX86AliasStosw = _kX86AliasStart + 25;

const int _kX86AliasJrcxz = _kX86AliasStart + 26;

// `x86::Gp::kIdAx`... and `x86::SReg::kIdEs`...
const int _kIdAx = 0, _kIdCx = 1, _kIdDx = 2, _kIdBx = 3;
const int _kIdSp = 4, _kIdBp = 5, _kIdSi = 6, _kIdDi = 7;
const int _kIdEs = 1, _kIdCs = 2, _kIdSs = 3, _kIdDs = 4, _kIdFs = 5;
const int _kIdGs = 6;

/// `Reg::kIdBad`.
const int _kIdBad = 0xFF;

/// `Mem::AddrType`.
const int _kAddrTypeAbs = 1, _kAddrTypeRel = 2;

/// `AsmParser`.
class AsmParser {
  final X86Assembler _emitter;
  final AsmTokenizer _tokenizer = AsmTokenizer();

  int _currentCommandOffset = 0;
  int _currentGlobalLabelId = Globals.kInvalidId;
  bool _endOfInput = false;

  UnknownSymbolHandler? _unknownSymbolHandler;
  Object? _unknownSymbolHandlerData;

  AsmParser(this._emitter);

  // ---------------------------------------------------------------------------
  // Accessors
  // ---------------------------------------------------------------------------

  X86Assembler get emitter => _emitter;

  // ---------------------------------------------------------------------------
  // Input Buffer
  // ---------------------------------------------------------------------------

  /// The input (`input()`), as bytes.
  Uint8List get input => _tokenizer.input;

  /// Sets the input to [input] encoded as UTF-8 (`set_input()`); returns
  /// whether the input is empty.
  bool setInput(String input) => setInputBytes(utf8.encode(input));

  /// Sets the input to [size] bytes of [input] (all by default).
  bool setInputBytes(Uint8List input, [int? size]) {
    size ??= input.length;

    _tokenizer.setInput(input, size);
    _currentCommandOffset = 0;
    _endOfInput = size == 0;

    return _endOfInput;
  }

  /// `is_end_of_input()`.
  bool get isEndOfInput => _endOfInput;

  /// `current_command_offset()`: offset of the command being parsed in the
  /// input bytes.
  int get currentCommandOffset => _currentCommandOffset;

  /// `next_token()`.
  AsmTokenType nextToken(AsmToken token, [int flags = ParseFlags.kNone]) =>
      _tokenizer.next(token, flags);

  /// `put_token_back()`.
  void putTokenBack(AsmToken token) => _tokenizer.putBack(token);

  // ---------------------------------------------------------------------------
  // Unknown Symbol Handler
  // ---------------------------------------------------------------------------

  UnknownSymbolHandler? get unknownSymbolHandler => _unknownSymbolHandler;
  Object? get unknownSymbolHandlerData => _unknownSymbolHandlerData;

  /// `set_unknown_symbol_handler()`.
  void setUnknownSymbolHandler(UnknownSymbolHandler? handler, [Object? data]) {
    _unknownSymbolHandler = handler;
    _unknownSymbolHandlerData = data;
  }

  /// `reset_unknown_symbol_handler()`.
  void resetUnknownSymbolHandler() => setUnknownSymbolHandler(null, null);

  // ---------------------------------------------------------------------------
  // Parser
  // ---------------------------------------------------------------------------

  /// Universal method that setups the input and then calls [parseCommand]
  /// until the end is reached. It returns [AsmJitError.ok] on success
  /// (which means that all commands were parsed successfully), otherwise
  /// an error code describing the problem.
  AsmJitError parse(String input) {
    setInput(input);
    return _parseAll();
  }

  /// [parse] of [size] bytes of [input] (all by default).
  AsmJitError parseBytes(Uint8List input, [int? size]) {
    setInputBytes(input, size);
    return _parseAll();
  }

  AsmJitError _parseAll() {
    while (!isEndOfInput) {
      final err = parseCommand();
      if (err != AsmJitError.ok) return err;
    }
    return AsmJitError.ok;
  }

  /// `parse_command()`.
  AsmJitError parseCommand() {
    final token = AsmToken();
    var tokenType = nextToken(token);

    _currentCommandOffset = token.data;

    if (tokenType == AsmTokenType.kSym) {
      final tmp = AsmToken();

      tokenType = nextToken(tmp);
      if (tokenType == AsmTokenType.kColon) {
        // Parse label.
        final label = AsmOperand();
        var err =
            _handleSymbol(this, label, token.input, token.data, token.size);
        if (err != AsmJitError.ok) return err;

        final labelId = _operandId(label.value);
        err = _guard(() => _emitter.bind(Label(labelId)));
        if (err != AsmJitError.ok) return err;

        // Must be valid if we passed through _handleSymbol() and bind().
        final le = _emitter.code.labelEntryOf(Label(labelId));

        if (le.labelType == LabelType.global) {
          _currentGlobalLabelId = labelId;
        }

        return AsmJitError.ok;
      }

      if (token.dataAt(0) == 0x2E) {
        // Parse directive (instructions never start with '.').
        final directive =
            _x86ParseDirective(token.input, token.data + 1, token.size - 1);

        if (directive == _kX86DirectiveAlign) {
          if (tokenType != AsmTokenType.kU64) return AsmJitError.invalidState;

          if (_u64Gt(tmp.u64Value, 0xFFFFFFFF) || !_isPowerOf2(tmp.u64Value)) {
            return AsmJitError.invalidState;
          }

          final err =
              _guard(() => _emitter.align(AlignMode.code, tmp.u64Value));
          if (err != AsmJitError.ok) return err;

          tokenType = nextToken(token);
          // Fall through as we would like to see EOL or EOF.
        } else if (directive >= _kX86DirectiveDB &&
            directive <= _kX86DirectiveDQ) {
          if (tokenType != AsmTokenType.kU64) return AsmJitError.invalidState;

          final nBytes = (directive == _kX86DirectiveDB)
              ? 1
              : (directive == _kX86DirectiveDW)
                  ? 2
                  : (directive == _kX86DirectiveDD)
                      ? 4
                      : 8;
          final maxValue = nBytes == 8 ? -1 : (1 << (nBytes * 8)) - 1;

          final db = BytesBuilder(copy: false);
          for (;;) {
            if (tokenType != AsmTokenType.kU64) {
              return AsmJitError.invalidState;
            }

            if (_u64Gt(tmp.u64Value, maxValue)) {
              return AsmJitError.invalidImmediate;
            }

            db.add(Uint8List.sublistView(tmp.valueBytes, 0, nBytes));

            tokenType = nextToken(tmp);
            if (tokenType != AsmTokenType.kComma) break;

            tokenType = nextToken(tmp);
          }

          final err = _guard(() => _emitter.embed(db.takeBytes()));
          if (err != AsmJitError.ok) return err;
        } else {
          return AsmJitError.invalidDirective;
        }
      } else {
        // Parse instruction.
        putTokenBack(tmp);

        final inst = _BaseInst();
        var err = _x86ParseInstruction(this, inst, token);
        if (err != AsmJitError.ok) return err;

        // Parse operands.
        var count = 0;
        final operands = List<Object?>.filled(6, null);
        int? memOp;

        for (;;) {
          tokenType = nextToken(token);

          // Instruction without operands...
          if ((tokenType == AsmTokenType.kNL ||
                  tokenType == AsmTokenType.kEnd) &&
              count == 0) {
            break;
          }

          // Parse {AVX-512} options that act as operand (valid syntax).
          if (tokenType == AsmTokenType.kLCurl) {
            const kAllowed = X86EmitOptions.kX86_ER |
                X86EmitOptions.kX86_SAE |
                X86EmitOptions.kX86_RN_SAE |
                X86EmitOptions.kX86_RD_SAE |
                X86EmitOptions.kX86_RU_SAE |
                X86EmitOptions.kX86_RZ_SAE;

            tokenType = nextToken(
                tmp, ParseFlags.kParseSymbol | ParseFlags.kIncludeDashes);
            if (tokenType != AsmTokenType.kSym &&
                tokenType != AsmTokenType.kNSym) {
              return AsmJitError.invalidState;
            }

            tokenType = nextToken(token);
            if (tokenType != AsmTokenType.kRCurl) {
              return AsmJitError.invalidState;
            }

            final option = _x86ParseAvx512Option(tmp.input, tmp.data, tmp.size);
            if (option == X86EmitOptions.kNone || (option & ~kAllowed) != 0) {
              return AsmJitError.invalidOption;
            }

            if (inst.hasOption(option)) return AsmJitError.optionAlreadyDefined;

            inst.addOptions(option);
            tokenType = nextToken(token);
          } else {
            if (count == operands.length) {
              return AsmJitError.invalidInstruction;
            }

            // Parse operand.
            final op = AsmOperand();
            err = _x86ParseOperand(this, op, token);
            operands[count] = op.value;
            if (err != AsmJitError.ok) return err;

            if (operands[count] is X86Mem) memOp = count;

            // Parse {AVX-512} option(s) immediately next to the operand.
            tokenType = nextToken(token);
            if (tokenType == AsmTokenType.kLCurl) {
              do {
                tokenType = nextToken(
                    tmp, ParseFlags.kParseSymbol | ParseFlags.kIncludeDashes);
                if (tokenType != AsmTokenType.kSym &&
                    tokenType != AsmTokenType.kNSym) {
                  return AsmJitError.invalidState;
                }

                tokenType = nextToken(token);
                if (tokenType != AsmTokenType.kRCurl) {
                  return AsmJitError.invalidState;
                }

                final size = tmp.size;
                final s = tmp.input;
                final str = tmp.data;
                int at(int i) => str + i < s.length ? s[str + i] : 0;

                int maskRegId;
                if (size == 2 &&
                    (at(0) == 0x6B || at(1) == 0x4B) && // 'k', 'K'
                    (maskRegId = (at(1) - 0x30) & 0xFFFFFFFF) < 8) {
                  if (count != 0) return AsmJitError.invalidOption;

                  if (inst.extraReg != null) {
                    return AsmJitError.optionAlreadyDefined;
                  }

                  inst.extraReg = X86KReg(maskRegId);
                } else if (size == 1 && (at(0) == 0x7A || at(1) == 0x5A)) {
                  // 'z', 'Z'
                  if (count != 0) return AsmJitError.invalidOption;

                  if (inst.hasOption(X86EmitOptions.kX86_ZMask)) {
                    return AsmJitError.optionAlreadyDefined;
                  }

                  inst.addOptions(X86EmitOptions.kX86_ZMask);
                } else {
                  final option = _x86ParseAvx512Option(s, str, size);
                  if (option != X86EmitOptions.kNone) {
                    if (inst.hasOption(option)) {
                      return AsmJitError.optionAlreadyDefined;
                    }
                    inst.addOptions(option);
                  } else {
                    final broadcast = _x86ParseAvx512Broadcast(s, str, size);
                    if (broadcast == X86Broadcast.kNone) {
                      return AsmJitError.invalidOption;
                    }

                    if (memOp == null ||
                        (operands[memOp] as X86Mem).broadcast !=
                            X86Broadcast.kNone) {
                      return AsmJitError.invalidBroadcast;
                    }

                    operands[memOp] = _memWith(operands[memOp] as X86Mem,
                        broadcast: broadcast);
                  }
                }

                tokenType = nextToken(token);
              } while (tokenType == AsmTokenType.kLCurl);
            }

            count++;
          }

          if (tokenType == AsmTokenType.kComma) continue;

          if (tokenType == AsmTokenType.kNL || tokenType == AsmTokenType.kEnd) {
            break;
          }

          return AsmJitError.invalidState;
        }

        count = _x86FixupInstruction(this, inst, operands, count);
        // A string alias without operands of `ins` and `outs` leaves its two
        // operands none (null).
        final ops = operands.sublist(0, count);

        err = InstAPI.validate(_emitter.code.env.arch, inst.instId, ops,
            options: inst.options, extraReg: inst.extraReg);
        if (err != AsmJitError.ok) return err;

        _emitter.instOptions = inst.options;
        _emitter.extraReg = inst.extraReg;
        err = _guard(() => _emitter.emit(
            inst.instId, [for (final op in ops) op ?? NoneOperand.instance]));
        if (err != AsmJitError.ok) return err;
      }
    }

    if (tokenType == AsmTokenType.kNL) return AsmJitError.ok;

    if (tokenType == AsmTokenType.kEnd) {
      _endOfInput = true;
      return AsmJitError.ok;
    }

    return AsmJitError.invalidState;
  }
}

/// `BaseInst`: instruction id, options and extra register.
final class _BaseInst {
  int instId = InstAPI.kIdNone;
  int options = X86EmitOptions.kNone;
  BaseReg? extraReg;

  bool hasOption(int option) => (options & option) != 0;
  void addOptions(int o) => options |= o;
}

/// Runs an emitter call and returns the upstream error it fails with (the
/// port's emitters throw).
AsmJitError _guard(void Function() f) {
  try {
    f();
    return AsmJitError.ok;
  } on AsmJitException catch (e) {
    return e.code;
  } on X86EmitError catch (e) {
    return _errorByName(e.error);
  }
}

/// The [AsmJitError] of an upstream error name (`InvalidInstruction`...).
AsmJitError _errorByName(String name) {
  final dartName = name.isEmpty
      ? name
      : name.substring(0, 1).toLowerCase() + name.substring(1);
  for (final e in AsmJitError.values) {
    if (e.name == dartName) return e;
  }
  return AsmJitError.unknown;
}

/// Unsigned 64-bit `a > b`.
bool _u64Gt(int a, int b) => (a ^ _kSignBit) > (b ^ _kSignBit);

const int _kSignBit = -0x8000000000000000;

/// `Support::is_power_of_2()` of an unsigned 64-bit value.
bool _isPowerOf2(int x) => x != 0 && (x & (x - 1)) == 0;

/// The id of an operand (`Operand_::id()`, the base id upstream stores for
/// every operand type): what `bind()` of a label operand uses.
int _operandId(Object? op) => switch (op) {
      Label() => op.id,
      BaseReg() => op.id,
      X86Mem() => _memBaseId(op),
      _ => 0,
    };

/// `Mem::base_id()`.
int _memBaseId(X86Mem m) => m.label?.id ?? m.base?.id ?? 0;

/// `Mem::has_base_reg()`.
bool _memHasBaseReg(X86Mem m) => m.label == null && m.base != null;

/// `Mem::segment_id()`.
int _memSegmentId(X86Mem m) => m.segment == null ? 0 : m.segment!.index + 1;

/// [m] with its size, segment (reset with [resetSegment]), broadcast or
/// address type changed (`set_size()`, `set_segment()`, `reset_segment()`,
/// `set_broadcast()`, the address type bits of the signature).
X86Mem _memWith(X86Mem m,
        {int? size,
        X86Seg? segment,
        bool resetSegment = false,
        int? broadcast,
        int? addrType}) =>
    X86Mem(
      base: m.base,
      index: m.index,
      scale: m.scale,
      displacement: m.displacement,
      size: size ?? m.size,
      segment: resetSegment ? null : segment ?? m.segment,
      label: m.label,
      broadcast: broadcast ?? m.broadcast,
      addrType: addrType ?? m.addrType,
    );

void _strToLower(List<int> dst, List<int> src, int offset, int size) {
  for (var i = 0; i < size; i++) {
    dst[i] = asciiToLower(src[offset + i]);
  }
}

int _combChar2(int a, int b) => (a << 8) | b;

int _x86RegisterCount(Arch arch, RegType regType) {
  if (arch == Arch.x86) return 8;

  if (regType == RegType.x86St ||
      regType == RegType.x86Mm ||
      regType == RegType.mask ||
      regType == RegType.tile) {
    return 8;
  }

  if (regType == RegType.vec128 ||
      regType == RegType.vec256 ||
      regType == RegType.vec512) {
    return 32;
  }

  return 16;
}

/// `op._init_reg(RegUtils::signature_of(rType), rId)`: the port's register
/// of [type] and [id].
BaseReg _initReg(RegType type, int id) => switch (type) {
      RegType.gp8Lo => X86Gp.r8(id),
      RegType.gp8Hi => X86Gp.r8h(id),
      RegType.gp16 => X86Gp.r16(id),
      RegType.gp32 => X86Gp.r32(id),
      RegType.gp64 => X86Gp.r64(id),
      RegType.vec128 => X86Xmm(id),
      RegType.vec256 => X86Ymm(id),
      RegType.vec512 => X86Zmm(id),
      RegType.mask => X86KReg(id),
      RegType.tile => X86Tmm(id),
      RegType.segment => X86SReg(id),
      RegType.control => X86CReg(id),
      RegType.debug => X86DReg(id),
      RegType.x86Mm => X86Mm(id),
      RegType.x86St => X86St(id),
      RegType.x86Bnd => X86Bnd(id),
      RegType.pc => X86Rip(id),
      _ => throw StateError('asmtk: no register of type $type'),
    };

const List<int> _gpLetterToRegIndex = [
  _kIdAx, // a
  _kIdBx, // b
  _kIdCx, // c
  _kIdDx, // d
];

const List<int> _srLetterToRegIndex = [
  _kIdBad, // a
  _kIdBad, // b
  _kIdCs, // c
  _kIdDs, // d
  _kIdEs, // e
  _kIdFs, // f
  _kIdGs, // g
  _kIdBad, // h
  _kIdBad, // i
  _kIdBad, // j
  _kIdBad, // k
  _kIdBad, // l
  _kIdBad, // m
  _kIdBad, // n
  _kIdBad, // o
  _kIdBad, // p
  _kIdBad, // q
  _kIdBad, // r
  _kIdSs, // s
];

const int _a = 0x61, _b = 0x62, _c = 0x63, _d = 0x64, _e = 0x65, _f = 0x66;
const int _h = 0x68, _i = 0x69, _k = 0x6B, _l = 0x6C, _m = 0x6D, _n = 0x6E;
const int _p = 0x70, _r = 0x72, _s = 0x73, _t = 0x74, _w = 0x77, _x = 0x78;
const int _z = 0x7A;

/// `x86_parse_register()`: parses the register named by [size] bytes of [s]
/// at [offset] into [op].
bool _x86ParseRegister(
    AsmParser parser, AsmOperand op, List<int> s, int offset, int size) {
  const kMinSize = 2;
  const kMaxSize = 5;

  if (size < kMinSize || size > kMaxSize) return false;

  // Bytes past the token are read as upstream reads them (the input is not
  // necessarily null terminated; past the end of the input reads 0).
  int at(int i) => i < s.length ? s[i] : 0;

  var p = offset;
  var sEnd = offset + size;

  var c0 = asciiToLower(s[offset]);
  final c1 = asciiToLower(s[offset + 1]);
  var c2 = size > 2 ? asciiToLower(s[offset + 2]) : 0;
  var cn = (c0 << 8) + c1;

  var rType = RegType.none;
  var rId = 0;

  bool done() {
    op.value = _initReg(rType, rId);
    return true;
  }

  // TrySpBpSiDi.
  bool? trySpBpSiDi() {
    if (cn == _combChar2(_s, _p)) {
      rId = _kIdSp;
      return done();
    }
    if (cn == _combChar2(_b, _p)) {
      rId = _kIdBp;
      return done();
    }
    if (cn == _combChar2(_s, _i)) {
      rId = _kIdSi;
      return done();
    }
    if (cn == _combChar2(_d, _i)) {
      rId = _kIdDi;
      return done();
    }
    return null;
  }

  // [AL|BL|CL|DL]
  // [AH|BH|CH|DH]
  // [AX|BX|CX|DX]
  // [ES|CS|SS|DS|FS|GS]
  var tried = false;
  if (size == 2 && c0 >= _a && c0 <= _s) {
    if (c0 <= _d) {
      rId = _gpLetterToRegIndex[c0 - _a];

      rType = RegType.gp8Lo;
      if (c1 == _l) return done();

      rType = RegType.gp8Hi;
      if (c1 == _h) return done();

      rType = RegType.gp16;
      if (c1 == _x) return done();
    }

    if (c1 == _s) {
      rId = _srLetterToRegIndex[c0 - _a];
      rType = RegType.segment;

      if (rId != _kIdBad) return done();
    }

    rType = RegType.gp16;
    if (trySpBpSiDi() case final r?) return r;
    tried = true;
  }

  // [SP|BP|SI|DI]
  // [SPL|BPL|SIL|DIL]
  // [EAX|EBX|ECX|EDX|ESP|EBP|EDI|ESI]
  // [RAX|RBX|RCX|RDX|RSP|RBP|RDI|RSI]
  // [RIP]
  if (!tried && size == 3) {
    if (c2 == _l) {
      rType = RegType.gp8Lo;
      if (trySpBpSiDi() case final r?) return r;
    } else if (c0 == _e || c0 == _r) {
      cn = (c1 << 8) | c2;
      rType = (c0 == _e) ? RegType.gp32 : RegType.gp64;

      if (c0 == _r && cn == _combChar2(_i, _p)) {
        rType = RegType.pc;
        return done();
      }

      if (cn == _combChar2(_a, _x)) {
        rId = _kIdAx;
        return done();
      }
      if (cn == _combChar2(_d, _x)) {
        rId = _kIdDx;
        return done();
      }
      if (cn == _combChar2(_b, _x)) {
        rId = _kIdBx;
        return done();
      }
      if (cn == _combChar2(_c, _x)) {
        rId = _kIdCx;
        return done();
      }

      if (trySpBpSiDi() case final r?) return r;
    }
  }

  // [R?|R?B|R?W|R?D]
  if (c0 == _r) {
    p++;
    rType = RegType.gp64;

    // Handle 'b', 'w', and 'd' suffixes.
    c2 = asciiToLower(s[sEnd - 1]);
    if (c2 == _b) {
      rType = RegType.gp8Lo;
    } else if (c2 == _w) {
      rType = RegType.gp16;
    } else if (c2 == _d) {
      rType = RegType.gp32;
    }
    sEnd -= (rType != RegType.gp64) ? 1 : 0;
  }
  // [XMM?|YMM?|ZMM?]
  else if (c0 >= _x && c0 <= _z && c1 == _m && c2 == _m) {
    p += 3;
    rType = RegType.values
        .firstWhere((t) => t.value == RegType.vec128.value + (c0 - _x));
  }
  // [K?]
  else if (c0 == _k) {
    p++;
    rType = RegType.mask;
  }
  // [ST?|FP?]
  else if ((c0 == _s && c1 == _t) | (c0 == _f && c1 == _p)) {
    p += 2;
    rType = RegType.x86St;
  }
  // [MM?]
  else if (c0 == _m && c1 == _m) {
    p += 2;
    rType = RegType.x86Mm;
  }
  // [BND?]
  else if (c0 == _b && c1 == _n && c2 == _d) {
    p += 3;
    rType = RegType.x86Bnd;
  }
  // [TMM?]
  else if (c0 == _t && c1 == _m && c2 == _m) {
    p += 3;
    rType = RegType.tile;
  }
  // [CR?]
  else if (c0 == _c && c1 == _r) {
    p += 2;
    rType = RegType.control;
  }
  // [DR?]
  else if (c0 == _d && c1 == _r) {
    p += 2;
    rType = RegType.debug;
  } else {
    return false;
  }

  // Parse the register index.
  rId = (at(p) - 0x30) & 0xFFFFFFFF;
  if (rId >= 10) return false;

  if (++p < sEnd) {
    c0 = (at(p++) - 0x30) & 0xFFFFFFFF;
    if (c0 >= 10) return false;
    rId = rId * 10 + c0;

    // Maximum register
    if (rId >= _x86RegisterCount(parser.emitter.code.env.arch, rType)) {
      return false;
    }
  }

  // Fail if the whole input wasn't parsed.
  if (p != sEnd) return false;

  // Fail if the register index is greater than allowed.
  if (rId >= 32) return false;

  return done();
}

/// `x86_parse_size()`: the size of a memory size specifier (`dword`...).
int _x86ParseSize(List<int> s, int offset, int size) {
  const kMinSize = 4;
  const kMaxSize = 7;

  if (size < kMinSize || size > kMaxSize) return 0;

  // Start from the end.
  final suffix = WordParser()
    ..addLowercasedChar(s, offset + size - 4, 0)
    ..addLowercasedChar(s, offset + size - 4, 1)
    ..addLowercasedChar(s, offset + size - 4, 2)
    ..addLowercasedChar(s, offset + size - 4, 3);

  if (suffix.test('word')) {
    // Parsed 'word'.
    if (size == 4) return 2;

    // Sizes of length '5':
    final wordSize = WordParser()..addLowercasedChar(s, offset, 0);

    if (size == 5) {
      // Check the most common first.
      if (wordSize.test('d')) return 4;
      if (wordSize.test('q')) return 8;
      if (wordSize.test('o')) return 16;
      if (wordSize.test('x')) return 16;
      if (wordSize.test('y')) return 32;
      if (wordSize.test('z')) return 64;

      // `fword` (aka far word, 16:32 m48 pointer) and `tword` (m80).
      if (wordSize.test('f')) return 6;
      if (wordSize.test('t')) return 10;
    }

    // Sizes of length '6':
    wordSize.addLowercasedChar(s, offset, 1);
    if (size == 6) {
      if (wordSize.test('mm')) return 8;
      if (wordSize.test('dq')) return 16;
      if (wordSize.test('qq')) return 32;
    }

    // Sizes of length '7':
    wordSize.addLowercasedChar(s, offset, 2);
    if (size == 7) {
      if (wordSize.test('xmm')) return 16;
      if (wordSize.test('ymm')) return 32;
      if (wordSize.test('zmm')) return 64;
    }
  }

  // Parsed 'byte'.
  if (suffix.test('byte')) {
    if (size == 4) return 1;

    // Sizes of length '5':
    final wordSize = WordParser()..addLowercasedChar(s, offset, 0);

    if (size == 5) {
      if (wordSize.test('t')) return 10;
    }
  }

  return 0;
}

/// `handle_symbol()`: resolves the label [name] (a global or a local
/// `parent.local` or `.local` label), asks the unknown symbol handler, or
/// creates the label.
AsmJitError _handleSymbol(AsmParser parser, AsmOperand dst, List<int> s,
    int nameOffset, int nameSize) {
  // Resolve global/local label.
  final emitter = parser._emitter;
  String str(int from, int size) => String.fromCharCodes(s, from, from + size);

  var localName = -1;
  var localNameSize = 0;
  var parentNameSize = nameSize;

  // Don't do anything if the name starts with "..".
  if (!(nameSize >= 2 && s[nameOffset] == 0x2E && s[nameOffset + 1] == 0x2E)) {
    for (var i = 0; i < nameSize; i++) {
      if (s[nameOffset + i] == 0x2E) {
        localName = nameOffset + i;
        break;
      }
    }
    if (localName >= 0) {
      parentNameSize = localName - nameOffset;
      localName++;
      localNameSize = (nameOffset + nameSize) - localName;
    }
  }

  var parent = Label.invalid;
  var label = Label.invalid;

  if (localName >= 0) {
    if (s[nameOffset] == 0x2E) {
      parent = parser._currentGlobalLabelId == Globals.kInvalidId
          ? Label.invalid
          : Label(parser._currentGlobalLabelId);
    } else {
      parent = emitter.labelByName(str(nameOffset, parentNameSize));
    }

    if (parent.isValid) {
      label = emitter.labelByName(str(localName, localNameSize), parent.id);
    }
  } else {
    label = emitter.labelByName(str(nameOffset, nameSize));
  }

  if (!label.isValid) {
    final handler = parser._unknownSymbolHandler;
    if (handler != null) {
      dst.reset();
      final err = handler(parser, dst, str(nameOffset, nameSize));
      if (err != AsmJitError.ok) return err;
      if (!dst.isNone) return AsmJitError.ok;
    }

    Label newNamedLabel(String name, LabelType type,
        [int parentId = Globals.kInvalidId]) {
      try {
        return emitter.newNamedLabel(name, type: type, parentId: parentId);
      } on AsmJitException catch (e) {
        // `BaseAssembler::new_named_label()` reports the error and returns
        // an invalid label.
        emitter.reportError(e.code, e.message);
        return Label.invalid;
      }
    }

    if (localName >= 0) {
      if (!parent.isValid) {
        if (parentNameSize == 0) return AsmJitError.invalidParentLabel;

        parent =
            newNamedLabel(str(nameOffset, parentNameSize), LabelType.global);
        if (!parent.isValid) return AsmJitError.outOfMemory;
      }
      label = newNamedLabel(
          str(localName, localNameSize), LabelType.local, parent.id);
      if (!label.isValid) return AsmJitError.outOfMemory;
    } else {
      label = newNamedLabel(str(nameOffset, nameSize), LabelType.global);
      if (!label.isValid) return AsmJitError.outOfMemory;
    }
  }

  dst.value = label;
  return AsmJitError.ok;
}

/// `x86_parse_operand()`.
AsmJitError _x86ParseOperand(AsmParser parser, AsmOperand dst, AsmToken token) {
  var type = token.type;
  var memSize = 0;
  final seg = AsmOperand();

  // Symbol, could be register, memory operand size, or label.
  if (type == AsmTokenType.kSym) {
    // Try register.
    if (_x86ParseRegister(parser, dst, token.input, token.data, token.size)) {
      if (dst.value is! X86SReg) return AsmJitError.ok;

      // A segment register followed by a colon (':') describes a segment of
      // a memory operand - in such case we store the segment and jump to
      // MemOp.
      final tTmp = AsmToken();
      if (parser.nextToken(token) == AsmTokenType.kColon &&
          parser.nextToken(tTmp) == AsmTokenType.kLBracket) {
        seg.value = dst.value;
        return _x86ParseMemOperand(parser, dst, token, memSize, seg.value);
      }
      parser.putTokenBack(token);
      return AsmJitError.ok;
    }

    // Try memory size specifier.
    memSize = _x86ParseSize(token.input, token.data, token.size);
    if (memSize != 0) {
      type = parser.nextToken(token);

      // The specifier may be followed by 'ptr', skip it in such case.
      if (type == AsmTokenType.kSym &&
          token.size == 3 &&
          asciiToLower(token.dataAt(0)) == _p &&
          asciiToLower(token.dataAt(1)) == _t &&
          asciiToLower(token.dataAt(2)) == _r) {
        type = parser.nextToken(token);
      }

      // Jump to memory operand if we encountered '['.
      if (type == AsmTokenType.kLBracket) {
        return _x86ParseMemOperand(parser, dst, token, memSize, null);
      }

      // Parse segment prefix otherwise.
      if (type == AsmTokenType.kSym) {
        // Segment register.
        if (!_x86ParseRegister(
                parser, seg, token.input, token.data, token.size) ||
            seg.value is! X86SReg) {
          return AsmJitError.invalidAddress;
        }

        type = parser.nextToken(token);
        if (type != AsmTokenType.kColon) return AsmJitError.invalidAddress;

        type = parser.nextToken(token);
        if (type == AsmTokenType.kLBracket) {
          return _x86ParseMemOperand(parser, dst, token, memSize, seg.value);
        }
      }

      return AsmJitError.invalidAddress;
    }

    // Must be label/symbol.
    return _handleSymbol(parser, dst, token.input, token.data, token.size);
  }

  // Memory address - parse opening '['.
  if (type == AsmTokenType.kLBracket) {
    return _x86ParseMemOperand(parser, dst, token, memSize, null);
  }

  // Immediate.
  if (type == AsmTokenType.kU64 || type == AsmTokenType.kSub) {
    final negative = type == AsmTokenType.kSub;
    if (negative) {
      type = parser.nextToken(token);
      if (type != AsmTokenType.kU64) return AsmJitError.invalidState;
    }

    dst.value = Imm(negative ? -token.i64Value : token.i64Value);
    return AsmJitError.ok;
  }

  return AsmJitError.invalidState;
}

/// The `MemOp` part of `x86_parse_operand()`: parses the memory operand
/// after its '[' into [dst].
AsmJitError _x86ParseMemOperand(AsmParser parser, AsmOperand dst,
    AsmToken token, int memSize, Object? seg) {
  Object? base;
  Object? index;

  var shift = 0;
  var offset = 0;
  var addrType = 0;

  // Parse address prefix - 'abs'.
  var type = parser.nextToken(token);
  if (type == AsmTokenType.kSym) {
    if (token.size == 3) {
      final addrMode = WordParser()
        ..addLowercasedChar(token.input, token.data, 0)
        ..addLowercasedChar(token.input, token.data, 1)
        ..addLowercasedChar(token.input, token.data, 2);

      if (addrMode.test('abs')) {
        addrType = _kAddrTypeAbs;
        type = parser.nextToken(token);
      } else if (addrMode.test('rel')) {
        addrType = _kAddrTypeRel;
        type = parser.nextToken(token);
      }
    }
  }

  // Parse "[base] + [index [* scale]] + [offset]" or
  // "[base + [offset]], [index [* scale]]".
  var commaSeparated = false;
  var opType = AsmTokenType.kAdd;

  for (;;) {
    if (type == AsmTokenType.kSym) {
      if (opType != AsmTokenType.kAdd) return AsmJitError.invalidAddress;

      final op = AsmOperand();
      if (!_x86ParseRegister(parser, op, token.input, token.data, token.size)) {
        // No label after 'base' is allowed.
        if (base != null) return AsmJitError.invalidAddress;

        final err =
            _handleSymbol(parser, op, token.input, token.data, token.size);
        if (err != AsmJitError.ok) return err;
      }

      type = parser.nextToken(token);
      opType = AsmTokenType.kInvalid;

      if (type != AsmTokenType.kMul) {
        // Prefer base, then index.
        if (base == null && !commaSeparated) {
          base = op.value;
        } else if (index == null) {
          index = op.value;
        } else {
          return AsmJitError.invalidAddress;
        }
        continue;
      } else {
        // Must be index.
        if (base is Label || index != null) {
          return AsmJitError.invalidAddress;
        }

        index = op.value;
        type = parser.nextToken(token);
        if (type != AsmTokenType.kU64) return AsmJitError.invalidAddressScale;

        switch (token.u64Value) {
          case 1:
            shift = 0;
          case 2:
            shift = 1;
          case 4:
            shift = 2;
          case 8:
            shift = 3;
          default:
            return AsmJitError.invalidAddressScale;
        }
      }
    } else if (type == AsmTokenType.kU64) {
      if (opType == AsmTokenType.kAdd) {
        offset += token.u64Value;
        opType = AsmTokenType.kInvalid;
      } else if (opType == AsmTokenType.kSub) {
        offset -= token.u64Value;
        opType = AsmTokenType.kInvalid;
      } else {
        return AsmJitError.invalidAddress;
      }
    } else if (type == AsmTokenType.kAdd) {
      if (opType == AsmTokenType.kInvalid) opType = type;
    } else if (type == AsmTokenType.kSub) {
      if (opType == AsmTokenType.kInvalid) {
        opType = type;
      } else {
        opType =
            opType == AsmTokenType.kSub ? AsmTokenType.kAdd : AsmTokenType.kSub;
      }
    } else if (type == AsmTokenType.kRBracket) {
      if (opType != AsmTokenType.kInvalid) return AsmJitError.invalidAddress;

      // Reverse base and index if base is a vector register.
      if (base is BaseReg && base.isVec) {
        if (index is BaseReg) return AsmJitError.invalidAddress;
        final t = base;
        base = index;
        index = t;
      }

      X86Mem mem;
      if (base != null) {
        // Verify the address can be assigned to the operand.
        if (offset != offset.toSigned(32)) {
          if (_u64Gt(offset, 0xFFFFFFFF)) {
            return AsmJitError.invalidAddress64Bit;
          }

          if (base is BaseReg && base.type == RegType.gp64) {
            return AsmJitError.invalidAddress64BitZeroExtension;
          }
        }

        // `base.as<x86::Gp>()`: an operand of the unknown symbol handler
        // that is not a register (an immediate) has no register type, so
        // upstream's memory operand has no base.
        final baseReg = base is BaseReg ? base : null;
        final disp32 = (offset & 0xFFFFFFFF).toSigned(32);
        if (base is Label) {
          mem = X86Mem(label: base, displacement: disp32);
        } else if (index is! BaseReg) {
          mem = X86Mem(base: baseReg, displacement: disp32);
        } else {
          mem = X86Mem(
              base: baseReg,
              index: index,
              scale: 1 << shift,
              displacement: disp32);
        }
      } else {
        if (index is! BaseReg) {
          mem = X86Mem(displacement: offset);
        } else {
          mem = X86Mem(index: index, scale: 1 << shift, displacement: offset);
        }
      }

      mem = _memWith(mem, size: memSize, addrType: addrType);

      if (seg is X86SReg) {
        mem = _memWith(mem, segment: X86Seg.values[seg.id - 1]);
      }

      dst.value = mem;
      return AsmJitError.ok;
    } else if (type == AsmTokenType.kComma) {
      if (commaSeparated) return AsmJitError.invalidAddress;

      opType = AsmTokenType.kAdd;
      commaSeparated = true;
    } else {
      return AsmJitError.invalidAddress;
    }

    type = parser.nextToken(token);
  }
}

/// `x86_parse_inst_option()`: an instruction option / prefix.
int _x86ParseInstOption(List<int> s, int offset, int size) {
  const kMinSize = 3;
  const kMaxSize = 8;

  if (size < kMinSize || size > kMaxSize) return X86EmitOptions.kNone;

  final word = WordParser();

  // Options of length '3':
  word
    ..addLowercasedChar(s, offset, 0)
    ..addLowercasedChar(s, offset, 1)
    ..addLowercasedChar(s, offset, 2);

  if (size == 3) {
    if (word.test('bnd')) return X86EmitOptions.kX86_Repne;
    if (word.test('rep')) return X86EmitOptions.kX86_Rep;
    if (word.test('rex')) return X86EmitOptions.kX86_Rex;
    if (word.test('vex')) return X86EmitOptions.kX86_Vex;

    return X86EmitOptions.kNone;
  }

  // Options of length '4':
  word.addLowercasedChar(s, offset, 3);

  if (size == 4) {
    if (word.test('evex')) return X86EmitOptions.kX86_Evex;
    if (word.test('lock')) return X86EmitOptions.kX86_Lock;
    if (word.test('long')) return X86EmitOptions.kLongForm;
    if (word.test('repe')) return X86EmitOptions.kX86_Rep;
    if (word.test('repz')) return X86EmitOptions.kX86_Rep;
    if (word.test('vex3')) return X86EmitOptions.kX86_Vex3;

    return X86EmitOptions.kNone;
  }

  // Options of length '5':
  word.addLowercasedChar(s, offset, 4);

  if (size == 5) {
    if (word.test('modrm')) return X86EmitOptions.kX86_ModRM;
    if (word.test('modmr')) return X86EmitOptions.kX86_ModMR;
    if (word.test('repne')) return X86EmitOptions.kX86_Repne;
    if (word.test('repnz')) return X86EmitOptions.kX86_Repne;
    if (word.test('short')) return X86EmitOptions.kShortForm;

    return X86EmitOptions.kNone;
  }

  // Options of length '8':
  word
    ..addLowercasedChar(s, offset, 5)
    ..addLowercasedChar(s, offset, 6)
    ..addLowercasedChar(s, offset, 7);

  if (size == 8) {
    if (word.test('xacquire')) return X86EmitOptions.kX86_XAcquire;
    if (word.test('xrelease')) return X86EmitOptions.kX86_XRelease;

    return X86EmitOptions.kNone;
  }

  return X86EmitOptions.kNone;
}

/// `x86_parse_avx512_option()`: `{sae}` and the embedded rounding options.
int _x86ParseAvx512Option(List<int> s, int offset, int size) {
  const kMinSize = 3;
  const kMaxSize = 6;

  if (size < kMinSize || size > kMaxSize) return X86EmitOptions.kNone;

  final word = WordParser();

  // Options of length '3':
  word
    ..addLowercasedChar(s, offset, 0)
    ..addLowercasedChar(s, offset, 1)
    ..addLowercasedChar(s, offset, 2);

  if (size == 3) {
    if (word.test('sae')) return X86EmitOptions.kX86_SAE;

    return X86EmitOptions.kNone;
  }

  if (size < 6) return X86EmitOptions.kNone;

  // Options of length '6':
  word
    ..addLowercasedChar(s, offset, 3)
    ..addLowercasedChar(s, offset, 4)
    ..addLowercasedChar(s, offset, 5);

  if (size == 6) {
    if (word.test('rn-sae')) {
      return X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RN_SAE;
    }
    if (word.test('rd-sae')) {
      return X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RD_SAE;
    }
    if (word.test('ru-sae')) {
      return X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RU_SAE;
    }
    if (word.test('rz-sae')) {
      return X86EmitOptions.kX86_ER | X86EmitOptions.kX86_RZ_SAE;
    }

    return X86EmitOptions.kNone;
  }

  return X86EmitOptions.kNone;
}

/// `x86_parse_avx512_broadcast()`: `{1to2}` ... `{1to64}`.
int _x86ParseAvx512Broadcast(List<int> s, int offset, int size) {
  const kMinSize = 4;
  const kMaxSize = 5;

  if (size < kMinSize || size > kMaxSize) return X86Broadcast.kNone;

  final word = WordParser();

  // Broadcast option of length '4':
  word
    ..addLowercasedChar(s, offset, 0)
    ..addLowercasedChar(s, offset, 1)
    ..addLowercasedChar(s, offset, 2)
    ..addLowercasedChar(s, offset, 3);

  if (size == 4) {
    if (word.test('1to2')) return X86Broadcast.k1To2;
    if (word.test('1to4')) return X86Broadcast.k1To4;
    if (word.test('1to8')) return X86Broadcast.k1To8;

    return X86Broadcast.kNone;
  }

  // Broadcast option of length '5':
  word.addLowercasedChar(s, offset, 4);

  if (size == 5) {
    if (word.test('1to16')) return X86Broadcast.k1To16;
    if (word.test('1to32')) return X86Broadcast.k1To32;
    if (word.test('1to64')) return X86Broadcast.k1To64;

    return X86Broadcast.kNone;
  }

  return X86Broadcast.kNone;
}

/// `x86_parse_directive()`: the directive after the '.'.
int _x86ParseDirective(List<int> s, int offset, int size) {
  if (size < 2) return 0;

  final word = WordParser()
    ..addLowercasedChar(s, offset, 0)
    ..addLowercasedChar(s, offset, 1);

  if (size == 2) {
    if (word.test('db')) return _kX86DirectiveDB;
    if (word.test('dw')) return _kX86DirectiveDW;
    if (word.test('dd')) return _kX86DirectiveDD;
    if (word.test('dq')) return _kX86DirectiveDQ;
    return 0;
  }

  if (size < 5) return 0;

  word
    ..addLowercasedChar(s, offset, 2)
    ..addLowercasedChar(s, offset, 3)
    ..addLowercasedChar(s, offset, 4);
  if (size == 5) {
    if (word.test('align')) return _kX86DirectiveAlign;
    return 0;
  }

  return 0;
}

/// `x86_parse_alias()`: instruction aliases asmtk handles itself.
int _x86ParseAlias(List<int> s, int size) {
  if (size < 3) return InstAPI.kIdNone;

  final word = WordParser()
    ..addLowercasedChar(s, 0, 0)
    ..addLowercasedChar(s, 0, 1)
    ..addLowercasedChar(s, 0, 2);
  if (size == 3) {
    if (word.test('sal')) return X86InstId.kShl;
    return InstAPI.kIdNone;
  }

  word.addLowercasedChar(s, 0, 3);
  if (size == 4) {
    if (word.test('insb')) return _kX86AliasInsb;
    if (word.test('insw')) return _kX86AliasInsw;
    if (word.test('insd')) return _kX86AliasInsd;
    return InstAPI.kIdNone;
  }

  word.addLowercasedChar(s, 0, 4);
  if (size == 5) {
    if (word.test('cmpsb')) return _kX86AliasCmpsb;
    if (word.test('cmpsw')) return _kX86AliasCmpsw;
    if (word.test('cmpsd')) return _kX86AliasCmpsd;
    if (word.test('cmpsq')) return _kX86AliasCmpsq;

    if (word.test('lodsb')) return _kX86AliasLodsb;
    if (word.test('lodsw')) return _kX86AliasLodsw;
    if (word.test('lodsd')) return _kX86AliasLodsd;
    if (word.test('lodsq')) return _kX86AliasLodsq;

    if (word.test('movsb')) return _kX86AliasMovsb;
    if (word.test('movsw')) return _kX86AliasMovsw;
    if (word.test('movsd')) return _kX86AliasMovsd;
    if (word.test('movsq')) return _kX86AliasMovsq;

    if (word.test('scasb')) return _kX86AliasScasb;
    if (word.test('scasw')) return _kX86AliasScasw;
    if (word.test('scasd')) return _kX86AliasScasd;
    if (word.test('scasq')) return _kX86AliasScasq;

    if (word.test('stosb')) return _kX86AliasStosb;
    if (word.test('stosw')) return _kX86AliasStosw;
    if (word.test('stosd')) return _kX86AliasStosd;
    if (word.test('stosq')) return _kX86AliasStosq;

    if (word.test('outsb')) return _kX86AliasOutsb;
    if (word.test('outsw')) return _kX86AliasOutsw;
    if (word.test('outsd')) return _kX86AliasOutsd;

    if (word.test('jrcxz')) return _kX86AliasJrcxz;

    return InstAPI.kIdNone;
  }

  return InstAPI.kIdNone;
}

/// `x86_parse_instruction()`: parses the instruction name and its
/// prefixes / options (`lock`, `rep`, `short`...) starting at [token].
AsmJitError _x86ParseInstruction(
    AsmParser parser, _BaseInst inst, AsmToken token) {
  final lower = Uint8List(32);

  for (;;) {
    var size = token.size;

    if (size > lower.length) return AsmJitError.invalidInstruction;

    _strToLower(lower, token.input, token.data, size);

    // Try to match instruction alias, as there are some tricky ones.
    inst.instId = _x86ParseAlias(lower, size);
    if (inst.instId == InstAPI.kIdNone) {
      // If that didn't work out, try to match instruction as defined by
      // AsmJit.
      inst.instId = InstAPI.stringToInstId(
          parser.emitter.code.env.arch, String.fromCharCodes(lower, 0, size));
    }

    if (inst.instId == InstAPI.kIdNone) {
      // Maybe it's an option / prefix?
      final option = _x86ParseInstOption(lower, 0, size);
      if (option == X86EmitOptions.kNone) {
        return AsmJitError.invalidInstruction;
      }

      // Refuse to parse the same option specified multiple times.
      if (inst.hasOption(option)) return AsmJitError.optionAlreadyDefined;

      inst.options |= option;
      if (parser.nextToken(token) != AsmTokenType.kSym) {
        return AsmJitError.invalidInstruction;
      }
    } else {
      // Ok, we have an instruction. Now let's parse the next token and
      // decide if it belongs to the instruction or not. This is required to
      // parse things such "jmp short" although we prefer "short jmp" (but
      // the former is valid in other assemblers).
      if (parser.nextToken(token) == AsmTokenType.kSym) {
        size = token.size;
        if (size <= lower.length) {
          _strToLower(lower, token.input, token.data, size);
          final option = _x86ParseInstOption(lower, 0, size);
          if (option == X86EmitOptions.kShortForm) {
            inst.options |= option;
            return AsmJitError.ok;
          }
        }
      }

      parser.putTokenBack(token);
      return AsmJitError.ok;
    }
  }
}

/// `x86_fixup_instruction()`: maps the string instruction aliases to their
/// instructions and operands and removes default segments; returns the
/// operand count.
int _x86FixupInstruction(
    AsmParser parser, _BaseInst inst, List<Object?> operands, int count) {
  if (inst.instId >= _kX86AliasStart) {
    final emitter = parser._emitter;
    final is32Bit = emitter.code.env.arch == Arch.x86;
    var memSize = 0;
    var isStr = false;

    bool isMem(int i) => operands[i] is X86Mem;

    switch (inst.instId) {
      case _kX86AliasInsb:
        memSize = 1;
        inst.instId = X86InstId.kIns;
        isStr = true;
      case _kX86AliasInsd:
        memSize = 4;
        inst.instId = X86InstId.kIns;
        isStr = true;
      case _kX86AliasInsw:
        memSize = 2;
        inst.instId = X86InstId.kIns;
        isStr = true;

      case _kX86AliasOutsb:
        memSize = 1;
        inst.instId = X86InstId.kOuts;
        isStr = true;
      case _kX86AliasOutsd:
        memSize = 4;
        inst.instId = X86InstId.kOuts;
        isStr = true;
      case _kX86AliasOutsw:
        memSize = 2;
        inst.instId = X86InstId.kOuts;
        isStr = true;

      case _kX86AliasCmpsb:
        memSize = 1;
        inst.instId = X86InstId.kCmps;
        isStr = true;
      case _kX86AliasCmpsd:
        memSize = 4;
        isStr = count == 0 || (count == 2 && isMem(0) && isMem(1));
        inst.instId = isStr ? X86InstId.kCmps : X86InstId.kCmpsd;
      case _kX86AliasCmpsq:
        memSize = 8;
        inst.instId = X86InstId.kCmps;
        isStr = true;
      case _kX86AliasCmpsw:
        memSize = 2;
        inst.instId = X86InstId.kCmps;
        isStr = true;

      case _kX86AliasMovsb:
        memSize = 1;
        inst.instId = X86InstId.kMovs;
        isStr = true;
      case _kX86AliasMovsd:
        memSize = 4;
        isStr = count == 0 || (count == 2 && isMem(0) && isMem(1));
        inst.instId = isStr ? X86InstId.kMovs : X86InstId.kMovsd;
      case _kX86AliasMovsq:
        memSize = 8;
        inst.instId = X86InstId.kMovs;
        isStr = true;
      case _kX86AliasMovsw:
        memSize = 2;
        inst.instId = X86InstId.kMovs;
        isStr = true;

      case _kX86AliasLodsb:
        memSize = 1;
        inst.instId = X86InstId.kLods;
        isStr = true;
      case _kX86AliasLodsd:
        memSize = 4;
        inst.instId = X86InstId.kLods;
        isStr = true;
      case _kX86AliasLodsq:
        memSize = 8;
        inst.instId = X86InstId.kLods;
        isStr = true;
      case _kX86AliasLodsw:
        memSize = 2;
        inst.instId = X86InstId.kLods;
        isStr = true;

      case _kX86AliasScasb:
        memSize = 1;
        inst.instId = X86InstId.kScas;
        isStr = true;
      case _kX86AliasScasd:
        memSize = 4;
        inst.instId = X86InstId.kScas;
        isStr = true;
      case _kX86AliasScasq:
        memSize = 8;
        inst.instId = X86InstId.kScas;
        isStr = true;
      case _kX86AliasScasw:
        memSize = 2;
        inst.instId = X86InstId.kScas;
        isStr = true;

      case _kX86AliasStosb:
        memSize = 1;
        inst.instId = X86InstId.kStos;
        isStr = true;
      case _kX86AliasStosd:
        memSize = 4;
        inst.instId = X86InstId.kStos;
        isStr = true;
      case _kX86AliasStosq:
        memSize = 8;
        inst.instId = X86InstId.kStos;
        isStr = true;
      case _kX86AliasStosw:
        memSize = 2;
        inst.instId = X86InstId.kStos;
        isStr = true;

      case _kX86AliasJrcxz:
        inst.instId = X86InstId.kJecxz;
    }

    if (isStr) {
      if (count == 0) {
        final regFactory = memSize == 1
            ? X86Gp.r8
            : memSize == 2
                ? X86Gp.r16
                : memSize == 4
                    ? X86Gp.r32
                    : X86Gp.r64;

        // `ptr_zsi()` / `ptr_zdi()`: [esi]/[edi] or [rsi]/[rdi] by the
        // native register size of the emitter.
        final ptrZsi = X86Mem(base: is32Bit ? esi : rsi);
        final ptrZdi = X86Mem(base: is32Bit ? edi : rdi);

        // String instructions aliases.
        count = 2;
        switch (inst.instId) {
          case X86InstId.kCmps:
            operands[0] = ptrZsi;
            operands[1] = ptrZdi;
          case X86InstId.kMovs:
            operands[0] = ptrZdi;
            operands[1] = ptrZsi;
          case X86InstId.kLods:
          case X86InstId.kScas:
            operands[0] = regFactory(_kIdAx);
            operands[1] = ptrZdi;
          case X86InstId.kStos:
            operands[0] = ptrZdi;
            operands[1] = regFactory(_kIdAx);
        }
      }

      for (var i = 0; i < count; i++) {
        final op = operands[i];
        if (op is X86Mem) {
          var mem = op;

          if (mem.size == 0) mem = _memWith(mem, size: memSize);

          if (_memBaseId(mem) == _kIdDi && _memSegmentId(mem) == _kIdEs) {
            mem = _memWith(mem, resetSegment: true);
          }

          operands[i] = mem;
        }
      }
    }
  }

  for (var i = 0; i < count; i++) {
    final op = operands[i];

    // If the parsed memory segment is the default one, remove it. AsmJit
    // always emits segment-override if the segment is specified, this is
    // good on AsmJit side, but causes problems here as it's not necessary to
    // emit 'ds:' everywhere if the input contains it (and it's common).
    if (op is X86Mem && op.hasSegment) {
      // Default to `ds` segment for most instructions.
      var defaultSegment = _kIdDs;

      // Default to `ss` segment if the operand has esp|rsp or ebp|rbp base.
      if (_memHasBaseReg(op)) {
        if (_memBaseId(op) == _kIdSp || _memBaseId(op) == _kIdBp) {
          defaultSegment = _kIdSs;
        }
      }

      if (_memSegmentId(op) == defaultSegment) {
        operands[i] = _memWith(op, resetSegment: true);
      }
    }
  }

  return count;
}
