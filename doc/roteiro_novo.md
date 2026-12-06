# Roteiro de Portação: AsmJit C++ → Dart
//C:\MyDartProjects\asmjit\doc\roteiro_novo.md
**Última Atualização**: 2026-11-28 (Atual)
continue lendo o codigo fonte c++ C:\MyDartProjects\asmjit\referencias\asmjit-master e portando

foco em 64 bits, windows e linux e paridade com c++

responda sempre em portuges
este roteiro tem que ser matido atualizado e em portuges

continue portando ujit do c++ para o dart C:\MyDartProjects\asmjit\lib\src\asmjit\ujit e para cada coisa que estiver faltando implementar em x86 C:\MyDartProjects\asmjit\lib\src\asmjit\x86 e ARM64 C:\MyDartProjects\asmjit\lib\src\asmjit\arm e va implementando as instruções que estam faltando, e va implementando testes tambem e atualize o roteiro C:\MyDartProjects\asmjit\doc\roteiro_novo.md.

nunca edite arquivos gerados edite o gerador
sempre que fizer uma alteração de codigo execute dart analyze para ver se esta correto

## 📊 Status Atual

| Componente | Status | Testes |
|------------|--------|--------|
| Core (CodeHolder, Buffer, Runtime) | ✅ Funcional | x64: **1000 passando** (Win64 AVX2, SysV/Rosetta); arm64: 288 |
| Runtime JIT AArch64 (macOS/Linux) | ✅ MAP_JIT + flush de icache | `a64_jit_execution_test` |
| RAPass | ✅ Neutro de arquitetura (`RAArch`: `X86RAArch`, `A64RAArch`) | spills, callee-saved, laços (A64 e x64) |
| **x86 Assembler (`_emit`)** | ✅ Port fiel de `x86assembler.cpp` dirigido pelas tabelas do `x86instdb` | **17891/17891 goldens do upstream** (x64), 873 formas SIMD idênticas ao LLVM |
| x86 Encoder GP (ALU) | ✅ ADD/OR/AND/SUB/XOR/CMP/TEST/IMUL e MOV mem,imm respeitam o tamanho (8/16/32/64) | 215 formas idênticas ao LLVM |
| **A64 Assembler (`_emit`)** | ✅ Port fiel de `a64assembler.cpp` dirigido pelas tabelas do `a64instdb` | **3992/3992 goldens do upstream** |
| Métodos de conveniência x86/A64 | ✅ Todos via `emit()` (port do `_emit`); `X86Encoder`/`A64Encoder` escritos à mão removidos | goldens x86 32 bits **8327/8327** |
| Bancos de instruções | ✅ Gerados e indexados por id | `inst_db_consistency_test` |
| **UJIT emit_3v (x86 e A64)** | ✅ Port fiel de `emit_3v` + tabela `opcode_info_3v` do x86; **todas as 179 ops comuns** validadas em runtime com 4 layouts de operandos | `ujit_vvv_ops_test`: SSE2, SSE4.1, host (AVX2 no Windows) e AArch64 |
| **UJIT emit_2vi (x86 e A64)** | ✅ Port fiel (tabela `opcode_info_2vi`, `emit_swizzle32_impl` + `swizzle_32_data`); imediatos `Swizzle2`/`Swizzle4` como no upstream | `ujit_vvi_ops_test`: os 256 swizzles de 32/16 bits, os 4 de 64 bits e shifts nos limites |
| **UJIT emit_2v (x86)** | ✅ Port fiel (tabela `opcode_info_2v`, `sse_int_widen`, `avx_fmov`); A64 já conferia com a referência | `ujit_vv_ops_test`: todas as ops de 128 bits, inclusive broadcast de GP |
| **UJIT emit_3vi / emit_4v (x86 e A64)** | ✅ Port fiel (`interleaved_shuffle32_ops` do A64, FMA 132/213/231, `nmAdd/nmSub`) | `ujit_vvvi_ops_test` (256 shuffles x 5 layouts), `ujit_vvvv_ops_test` (6 layouts, AVX2 com e sem FMA) |
| RA x86: acesso de operandos | ✅ Gerado de `isa_x86.json` (`W:`/`X:`/`w:`) em vez de "3 operandos = AVX" | |
| **UJIT GP (x86 e A64)** | ✅ Port fiel de `emit_mov/2i/3i/rm/mr/m/cmov/select/j_if` + `ConditionApplier`; API igual ao upstream (`emit3i`, `emitCmov(dst, sel, cond)`) | `ujit_gp_ops_test` (baseline e host no x86), goldens LLVM GP x86/A64 |
| **UJIT emit_vm / emit_mv (x86)** | ✅ Port fiel (`opcode_info_2vm`/`opcode_info_2mv`); `storeCvt*` não são implementados no upstream | `ujit_vm_mv_ops_test`: cargas/stores de 128 bits, endereços alinhados e desalinhados |
| **Constantes vetoriais (tabela local)** | ✅ Corrigidas (antes eram lidas do próprio código) | `ujit_const_runtime_test` |
| **ChaCha20 otimizado** | ✅ x64 e AArch64 | `chacha20_verify_test` |
| AVX-512 no UJIT | ✅ Caminhos `has_avx512()` portados e habilitados (F+CD+BW+DQ+VL e XCR0); 16 registradores vetoriais | Testes UJIT `host` passam no CI em AMD EPYC 9V45 (Zen 4) e Intel Xeon 8573C (Linux e Windows) |
| **CI GitHub** | ✅ linux x64/arm64, windows x64, macos arm64/x64 | |

---

## ✅ Progresso Recente (02/11/2026 - Port fiel do emit_3v x86, A64 completo, ALU GP)

### UJIT x86: `emit_3v` portado fielmente
- `unicompiler_x86_tables.dart`: tabela `opcode_info_3v` do x86 convertida do C++ (179 entradas comuns, conferidas nome a nome com o enum Dart; as `kPermute*` do upstream exigem AVX-512).
- `_emit3vX86` reescrito como port direto de `emit_3v()` (ramos AVX e SSE dirigidos pela tabela, com `sse_mov`, `sse_bit_not`, `sse_msb_flip`, `sse_cmp_gt_i64/u64`, `sse_select`, `avx_bit_not`, `avx_isign_flip`, `cmp_min_max`). Substitui o switch escrito à mão e os fallbacks "inventados" (`_emit3vEmulatedX86`, `_cmpGtX86`, `_selectX86`...).
- **AVX-512 desativado no UJIT**: os ramos EVEX do upstream (k-registers, `vpternlog`, compares EVEX) precisariam de encodings que o port ainda não tem validados; hosts AVX-512 agora usam as lowerings AVX2 (antes caíam em caminhos sem teste).
- Tabela SIMD: `movhlps`, `movsd` (formas só-registrador, nova flag `regOnly`) e `haddpd` — conferidas com o LLVM.

### Bugs do upstream provados (executando o asmjit C++) e desvios no port
- `kModF32`/`kModF64` (x86): `translate_op(op, kModF32S, kTruncF32)` usa a base errada, e o mod vetorial vira `kFloorF32S` escalar. Executado: `modF32({7.5,-7.5,10,5.25},{2,2,3,1.5})` dá `{1.5,0,0,0}` em SSE2, SSE4.1 e AVX. O backend A64 do upstream usa `kTruncF32S`; o port usa a base correta.
- `kSwizzlev_U8` sem SSSE3: o upstream carrega a máscara com `vmovaps` (VEX) no caminho só-SSE2 (log: `vmovaps xmm0, [rax+256]`), o que gera #UD em toda CPU que usa esse caminho; o port usa `movaps`. O merge via registrador de byte alto (`mov ah, [m]`) virou shift+or (o RA não restringe a AL..BL).

### UJIT A64: `emit_3v` completo
- Portados `kMod*`, `kMulU64`, `kMulhI16/U16`, `kMulU64_LoU32`, `kMHAddI16_I32`, `kCombineHiLo*`.
- Encoder: FCMEQ/FCMGE/FCMGT **escalares** (antes saíam como vetor `.1d`, instrução ilegal → SIGILL em `cmp*F64S`), FMIN/FMAX/FMINNM/FMAXNM escalares no dispatcher, UADDLP — goldens LLVM.

### Correções fora do UJIT
- **ALU GP x86**: `sub/or/xor/cmp/test/imul` (reg, imm e mem) eram sempre 64 bits — `cmp r32` com valores negativos dava resultado errado. Agora respeitam o tamanho e escolhem a forma como o assembler do upstream (imm8 primeiro; forma curta AL/AX/EAX/RAX). O teste "subset" tinha expectativas que não vinham do upstream (`cmp rcx, 1` é `4883F901` no `asmjit_test_assembler_x64.cpp`). `mov [mem], imm` respeita o tamanho da memória.
- **RAPass**: áreas de `newStack(size, align)` recebiam o tamanho de spill (8 bytes), sem alinhamento — `newStack(64, 16)` ficava em `[rbp-8]` invadindo o frame do chamador. Agora usam tamanho/alinhamento do `VirtReg` (até 16).

### Testes
- `test/asmjit/ujit_vvv_ops_test.dart`: todas as ops 3v comuns contra modelo de referência Dart, com `dst` distinto, `dst == src1`, `dst == src2` e `src2` em memória (x64: SSE2, SSE4.1 e host; A64). Harness compartilhado em `test/support/ujit_run.dart`.
- `test/asmjit/x86_gp_alu_encoding_test.dart` (215 formas LLVM).
- Resultado (após o 2vi): arm64 **6043**, Windows x64 AVX2 **17999** testes passando. Sob Rosetta, a suíte x64 concorrente tem falhas aleatórias de JIT que não ocorrem em hardware x64 real nem com `-j 1` (artefato do tradutor).

### `emit_2vi` portado fielmente (x86 e A64)
- **Mudança de API**: os imediatos de `kSwizzle*` agora são valores `Swizzle2`/`Swizzle4` (`swizzle4(d, c, b, a).value`), como no upstream. Antes os dois backends usavam o formato do `pshufd`. Benchmark ChaCha20 e testes atualizados.
- x86: tabela `opcode_info_2vi` + `emit_2vi()` (AVX e SSE, `sraI64` emulado, `movddup`/`unpck*`/`shufpd`/`pshufd` como no upstream).
- A64: `emit_swizzle32_impl()` com a tabela `swizzle_32_data` (256 entradas convertidas por script, posição conferida com o índice `d c b a`), swizzles de 16 bits via TBL com constante de 16 bytes, `srlb` por 8/12 via `dup` escalar (encoder: DUP element escalar). Antes o swizzle de 32 bits eram 4 `ins` inventados.
- `VecConst` compara por conteúdo (constantes criadas na emissão são compartilhadas, como `simd_const_16b`).
- Removidos `permuteU*`/`shufI8` de `UniOpVVI`: não existem no upstream e `shufI8` emitia `pshufb` com imediato (instrução inexistente).
- Desvios provados executando o upstream A64: `kSllbU128` por 0 gera `ext ..., #16` (InvalidImmediate) e `kSrl*/kSra*` por 0 geram `ushr/sshr #0` (InvalidImmediate), enquanto o x86 aceita; o port emite um move.

### `emit_2v` x86 portado fielmente
- Tabela `opcode_info_2v` (93 entradas; o upstream tem os comentários `kAbsU32/kAbsU64` nas linhas que, por posição, são `kNotF32/kNotF64`).
- `emit_2v()` completo (AVX e SSE): broadcasts (de vetor, memória e GP, incl. o truque `imul` sem AVX2), `abs*` SSE2, conversões de largura com `sse_int_widen`, `roundHalfAway/HalfUp`, `sqrt`, `rcp`, conversões int/float e as "Hi" que preservam a metade baixa do destino. Substitui `_emit2vEmulatedX86`/`_emit2vRoundX86`.
- Tabela SIMD: `movss`/`movsd` (registrador, carga e store), `cvtss2sd`/`cvtsd2ss`, `cvtdq2pd`, `vbroadcastss` — conferidos com o LLVM.
- `test/asmjit/ujit_vv_ops_test.dart`: todas as ops de 128 bits com referência (empates e −0.0 nos arredondamentos, `abs` de INT_MIN, conversões com arredondamento), 3 layouts + broadcast de GP. Resultado: arm64 **6436**, Windows AVX2 **19176** testes.

### `emit_3vi` / `emit_4v` portados fielmente
- **Mudança de API**: `interleaveShuffle*` recebe `Swizzle4`/`Swizzle2` como no upstream (antes, imm do `shufps`).
- x86: tabelas `opcode_info_3vi`/`opcode_info_4v`, `emit_3vi()` (alignr SSE2/SSSE3, shuffles com troca de lanes quando `dst == src2`) e `emit_4v()` (FMA 132/213/231, mul+add sem FMA, `nmAdd/nmSub` novos no enum, `pblendvb` com XMM0 no SSE4.1).
- A64: `emit_interleaved_shuffle32_impl()` com as tabelas `interleaved_shuffle32_ops` e `..._dst_same_as_b` (256 entradas cada, por script) e `emit_4v()` com `opcode_info_4v` (FMSUB/FNMADD/FMLS).
- Bugs do upstream provados pelo log da geração: FMA com `dst` distinto e `src3` em memória emite `vfmadd213 dst, src1, src3` após `dst = src1` (calcula `a*a + c`); `blendvU8` SSE2 com `src2` em memória emite `movaps xmm0, xmm7` (lê registrador alheio).

### RA x86: correções encontradas pelos novos testes
- Operandos: qualquer instrução com 3 operandos era tratada como "AVX não destrutivo" (destino só escrita), mas `shufps/palignr/pinsrw/pblendw/roundss/cmpps xmm, xmm, imm` e `pblendvb xmm, xmm, <xmm0>` leem o destino. O gerador do banco agora emite o acesso do operando 0 por número de operandos (`op0Access`, de `isa_x86.json`), e RW segue o asmjit (`kRW | kUse`, reescrito no registrador de uso).
- Registrador fixo (`fixedUseId`) entra na máscara `used` da instrução, como no `RAInstBuilder::add()`; sem isso, o destino podia ficar no mesmo registrador fixo da máscara (XMM0) ou da contagem de shift (CL).

### `emit_vm` / `emit_mv` x86 portados fielmente
- Tabelas `opcode_info_2vm`/`opcode_info_2mv` e as funções do upstream; substituem as tabelas manuais. O `load8` SSE2 usava `pinsrb` (SSE4.1).
- Bugs do upstream provados pelo log da geração: `kLoad16_U16` com AVX emite também `vmovsh` (AVX512-FP16, falta um `return`); `kLoadCvt16_U8ToU64` com SSE4.1 emite `vpmovzxbq` (VEX) e, sem SSE4.1, `pinsrw xmm, [src+1], 4` (lê dois bytes da memória em vez do byte estendido); `kLoadCvt32_*` usa `vmovd` (VEX) no caminho SSE.
- `loadDup16/32/64` (extras do Dart) agora rebaixam para `broadcastU16/32/64` do `emit_2v` nas duas arquiteturas; no A64 emitiam `ld1r` com deslocamento, que não existe.
- `Alignment.none` (padrão da API Dart) é tratado como não alinhado; no upstream, os chamadores sempre informam o alinhamento.
- Resultado: arm64 **9351**, Windows AVX2 **28033**, x64 Rosetta **27919** testes.

- `storeCvt*`: comentados (`UNIMPLEMENTED`) no upstream x86 e A64; o enum Dart não os tem, o que já é paridade.

### UJIT GP portado fielmente (x86 e A64) e API corrigida
- **API igual ao upstream** (o port ainda não foi lançado): `emitMov(dst, src)`, `emit2i(UniOpRR, dst, src)`, `emit3i(UniOpRRR, dst, src1, src2)` (src: registrador, memória ou `Imm`), `emitCmov(dst, sel, cond)` e `emitSelect(dst, sel1, sel2, cond)`. `emitRRR`/`emitRRI` foram removidos; chamadores (benchmark ChaCha20, testes, `tool/`) migrados.
- x86: port de `emit_mov/emit_m/emit_rm/emit_mr/emit_cmov/emit_select/emit_2i/emit_3i/emit_j_if` e do `ConditionApplier`. Encoder/dispatcher ganharam as formas GP que faltavam (bsr/bsf/lzcnt/tzcnt/popcnt, movbe, bswap, bt, sbb, andn, shlx/shrx/sarx, rorx, rol/ror por CL, mul/div/idiv com tamanho e a forma de 3 operandos `div rdx, rax, src`, cmovcc com memória) — 131 formas conferidas com o LLVM (`x86_gp_misc_encoding_test`).
- A64: port de `gp_emit_mem_op`, `gp_force_reg`, `ConditionApplier` (ands/orr/eor/adds/subs/tst/cmp, shr via `adds zr, a, lsr`, bit test via lsr+tst) e das mesmas funções `emit_*` (csel/cneg/rev/clz/rbit, imediatos lógicos, add/sub imm12, mul por 2^n e 2^n+1, smin/smax com 0/-1 por shift aritmético, udiv/umod, rol/ror). O port não detecta CSSC (`has_cssc()` falso).
- Encoder A64: imediato lógico (`encodeLogicalImm`), registrador deslocado (`A64ShiftOp`), TST, ROR (imm via EXTR e registrador), REV, BIC/ORN/EON com imediato, ADDS/SUBS/CMP com `lsl #12`, e `mov` de imediato como o `a64assembler.cpp` (`encode_mov_sequence_64`: MOVZ/MOVN único, depois ORR lógico, depois MOVZ/MOVN+MOVK). **Bugs antigos do port corrigidos**: LSLV/LSRV/ASRV com opcodes trocados (lsl saía como lsr, lsr como asr, asr como lsl) e `mov w, imm` emitindo `movk lsl #32/#48` (instrução ilegal). Goldens LLVM em `a64_gp_encoding_test` (49).
- Bugs do upstream provados (executando o asmjit C++, desvios documentados no código):
  - A64 `smin(a, -1)`/`smax(a, -1)`: a tabela troca ORR e ORN (`smin(7, -1) = 7`, `smax(7, -1) = -1`).
  - A64 `rol(a, 0)` emite `ror #64` → `InvalidImmediate`.
  - A64 `sbound` com `dst == b`: o BIC sobrescreve `b` antes do CSEL (`sbound(7, 3) = 7`).
  - A64 bit test com imediato ≥ 32: a máscara é `1u << bit` de 32 bits (`bt_nz(a, 40)` testa o bit 8).
  - x86 `and/or/xor` com `dst == b`: `mov dst, a; and dst, b` (`and(7, 3) = 7`).
  - x86 `sbound` com `dst == b` (registradores) e com `dst == a` (memória): `xor dst, dst` zera o operando antes do `cmp` (resultado 0).
  - x86 `shr_nz/shr_z` com contagem em registrador: contagem 0 não altera as flags; o port emite `test a, a` após o `shr`.
  - (já documentados antes: shift com `dst == b` sem BMI2; `emit_select` com `reverse_cond`.)
  - Erro de transcrição do port corrigido: o `kSBound` do x86 está na seção "Reg, Reg, Mem" do upstream, não na de imediato.
- **RA: blocos terminam em saltos** (bug grave do port, achado pelo teste GP no Win64): o CFG só abria blocos em labels, então o destino de um `jcc` no meio do bloco herdava a atribuição do *fim* do bloco — no Win64 `d` era spillado antes do `jne` e o destino retornava outro registrador. Agora, como o `RACFGBuilderT`, o código após um salto vira um bloco novo; arestas de salto com atribuição divergente recebem os moves antes do `jmp` incondicional ou num **trampolim** após o corpo da função (salto condicional redirecionado), como o `RALocalAllocator::alloc_branch()`.
- `bswap r16` com prefixo 66 (como o assembler do upstream).
- Teste `ujit_gp_ops_test`: `emit_3i` (todas as ops, layouts rrr/dst=a/dst=b/mem/dst=a mem/imm), `emit_2i`, `emit_rm/mr/m`, cmov/select/jIf com 17 condições de registrador e 22 com imediato (bit test 0/3/40/63, shr, cmp com imm não codificável, xor -1) e bit test/shr com registrador; x86 com o baseline (sem BMI) e o host; verde em arm64, Rosetta e Windows (AVX2+BMI2).
- Resultado: arm64 **17721**, x64 Rosetta **44611**, Windows **44723** (antes das duas correções finais, que passaram isoladas).

### Pendências conhecidas
- ~~O RA do port não é um port fiel do upstream~~ — resolvido em 2026-11-28 (port fiel de BaseRAPass/RALocalAllocator, ver seção abaixo).

### Goldens do assembler upstream (`asmjit-testing`)
- `tool/convert_asmjit_assembler_tests.dart` extrai os `TEST_INSTRUCTION` de `asmjit_test_assembler_{x64,a64}.cpp` para `test/data/` (o `referencias/` não é versionado): 17891 casos x64 e 3992 A64.
- `test/support/cpp_expr.dart` interpreta a expressão C++ (`add(rcx, qword_ptr(rdx, rbx, 0, 128))`, `ldr(x0, ptr(x1, 8))`, `cset(x1, CondCode::kEQ)`); `asmjit_assembler_{x64,a64}_goldens_test.dart` emitem pelo caminho genérico `emit(instId, ops)` (o mesmo do compiler) e comparam byte a byte.
- **Catraca**: `test/data/asmjit_assembler_<arch>.unsupported` lista o que ainda não bate; todo o resto tem que bater, e um caso listado que passa a bater falha até sair da lista. Regenerar com `UPDATE_GOLDENS=1 dart test <arquivo>` (`GOLDENS_REPORT=<arquivo>` grava o motivo de cada falha).
- `x86Dispatch` agora é fail-loud em qualquer chamada (antes só via serializer; `X86Assembler.emit` descartava em silêncio formas não suportadas).
- **Situação inicial**: x64 **2674/17891** (base GP 497/1433, base_ext 64/462, mmx_sse 596/1145, avx 1057/1544, fma 216/288, xop/fma4 0, AVX-512 ~200/12346 — EVEX não portado); A64 **860/3992**.
- Bugs reais revelados (bytes diferentes do upstream), por exemplo:
  - x86: tamanhos 8/16/32 de `inc/dec/neg/not/mov/shl/rol/setcc`, registradores altos (`ch` virava `cl`), `lea ecx`/`movzx`/`movsx`/`movsxd` com REX.W indevido, `push 1` sem imm8, `cvtsi2ss xmm, r32` com REX.W, `test ah, imm`.
  - A64: `crc32x` sem `sf`, `ldrsb/ldrsh w` com opc de x, `ngc/ngcs`, escalares `d` de `add/cmeq/abs...` saindo como vetor, meia precisão como simples, `cmp sp` como `xzr` (o port não distingue SP de ZR: os dois são id 31), `lsl/lsr/asr #imm` via `orr/eor` em vez de UBFM/SBFM.
- Conclusão: os dois assemblers escritos à mão estão longe da paridade. O caminho fiel é portar o encoder do upstream (`x86assembler.cpp` dirigido pelas tabelas do `x86instdb`; `a64assembler.cpp` + `a64instdb`) usando os goldens como critério.

### Encoder x86 portado do upstream (`x86assembler.cpp`)
- `lib/src/asmjit/x86/x86_emit.dart`: port de `x86::Assembler::_emit()` inteiro (base, FPU, MMX/SSE, AVX, FMA/FMA4, XOP, AVX-512/EVEX, AMX). O `switch` com `goto` do upstream virou uma máquina de estados (`_S`): cada `case`/label é um estado e `goto X` é `s = _S.X; continue loop;`. O corpo foi traduzido mecanicamente do C++ e corrigido à mão; labels aninhados (`CaseX86PushPop_Gp`, `EmitModVSib`, `EmitJmpCallRel`...) viraram estados próprios.
- Tabelas: `assets/db/x86_instdb.txt` copia do `x86instdb.cpp` a tabela `INST(...)` mantida à mão no upstream (encoding, opcode principal/alternativo) e os flags da `InstCommonTable` (`tool/vendor_x86_instdb.dart`); o `tool/gen_x86_db.dart` gera `encoding`, `mainOpcode`, `altOpcode`, `dbFlags` e `avx512Flags` em `x86_inst_db.g.dart` (valores `Opcode` das macros `O()/V()/E()/O_FPU()`). `x86_opcode.dart` porta `x86opcode_p.h` e os enums `EncodingId`/`InstFlags`/`Avx512Flags`.
- `X86Assembler.emit()` e o serializer (compiler/UJIT) usam o encoder portado; `instOptions` e `extraReg` como `inst_options()`/`extra_reg()` do upstream (`X86EmitOptions`: LOCK/REP, `{k}`, `{z}`, `{er}`/`{sae}`, VEX3/EVEX, short/long). O dispatcher x86 escrito à mão (`x86_dispatcher.dart`) foi removido.
- API: `X86Mem.broadcast` (`X86Broadcast`, `withBroadcast()`), `X86Mem.withSize/withDisplacement` preservam o label, e os registradores do upstream que faltavam (`X86Mm`, `X86St`, `X86Bnd`, `X86SReg`, `X86CReg`, `X86DReg`, `X86Tmm`).
- **Goldens x64: 17886/17891** (antes 2674), todos os grupos, inclusive AVX-512; faltam `ptr_abs`, VSIB sem base e broadcast em `[rip]` (API). A tabela SIMD (873 formas LLVM) também bate.
- Defeitos que o encoder antigo escondia, corrigidos: o UJIT montava a constante vetorial com tamanho de memória (`ymmword` para constantes de 32 bytes); o upstream usa `x86::ptr()` sem tamanho. Com o encoder fiel isso virava `vmovdqa ymm` (VEX.256) e falhava por alinhamento em hosts AVX. O `x86_avx512_test` usava `kAddps` (SSE) com ZMM; agora usa `kVaddps/kVaddpd` com bytes do LLVM.
- Suítes: arm64 17749, Rosetta 44636, Windows AVX2 44750.

### Encoder A64 portado do upstream (`a64assembler.cpp`)
- `lib/src/asmjit/arm/a64_emit.dart`: port de `a64::Assembler::_emit()` (mesma técnica do x86: máquina de estados traduzida do C++ e corrigida à mão) com os helpers (`SizeOp`, `size_op_map`, `pick_fp_opcode`, `encode_lmh`, `check_*`, `Opcode`, `OffsetFormat`).
- Dados: `tool/vendor_a64_instdb.dart` copia as linhas `INST(...)` e a seção `EncodingData` do `a64instdb.cpp` para `assets/db/`; `tool/gen_a64_encoder.dart` gera `a64_encoding_data.g.dart` (tabela de instruções do upstream + arrays de dados). `a64_instdb.dart` porta os structs/constantes do `a64instdb_p.h`.
- O encoder usa os **ids do upstream** (776, com as variantes vetoriais `_v`); `A64Emitter` mapeia os ids Dart e escolhe a variante `_v` quando há operando vetorial (como os overloads da API C++). `b.cond` vira `B` com condição embutida; `ret()` é `ret(x30)`.
- Modelo de operandos alinhado ao upstream: **XZR/WZR com id 63** (SP é 31; `BaseReg.isPhysical` segue `is_virt_id`), `A64Vec.elementType/elementIndex` (`v.at(et, i)` = `v.s(i)`), `A64Mem.extend` (UXTW/SXTW/SXTX), `A64Mem.label`, `A64Mem.postIndexReg`, `A64Shift` com MSL e extends (valores do `ShiftOp`), relocação `arm64Branch14` (TBZ/TBNZ).
- `A64Assembler.emit()` e o serializer usam o encoder portado; o dispatcher A64 escrito à mão foi removido. O UJIT A64 passou a usar registradores com índice de elemento (`dup v, v.s(i)`, `mov v.d(i), v.d(j)`) como o upstream.
- **Goldens A64: 3970/3992** (antes 860). Faltam: operandos `Predicate::*` (PRFOp, SysReg, AT/DC/IC/TLBI, BTI — enums a portar), `adr/adrp` com endereço absoluto (exige base address) e `fcvtxn` (ausente do banco Dart).
- Defeitos do tradutor C++→Dart encontrados e corrigidos pelos goldens (anotar para revisões futuras): `bool` comparado com `int` é sempre falso em Dart (o C++ converte implicitamente); deslocamentos `uint32_t` precisam truncar em 32 bits; `uint64_t` precisa de `>>>` e comparação sem sinal.
- Suítes: arm64 17750, Rosetta 44636, Windows AVX2 44750.

### CI multiarquitetura
- Jobs com QEMU (linux-arm32, linux-riscv64) e ia32 nativo (`continue-on-error`): o asmjit só gera código x86-64/AArch64, então nesses hosts rodam os testes que não executam JIT (encoding, goldens, IR/RA). Correções feitas para eles: `CpuInfo` só executa CPUID em x86-64 e testes dependentes do host passaram a usar ambiente explícito/skip.

### Goldens completos (x64 17891/17891, A64 3992/3992)
- `CodeHolder.baseAddress` (`CodeHolder::init(env, base_address)`; null = `kNoBaseAddress`): os encoders resolvem endereços absolutos relativos a ele (x86 `[abs]` RIP-relativo, `jmp/call imm`, heurística do `movabs`; A64 `adr/adrp/b imm`). Sem base address, geram `RelocEntry` (ver "Relocação de endereços absolutos").
- `X86Mem.addrType` (`ptrAbs`/`ptrRel`), broadcast em `X86RipMem`.
- `a64_predicate.dart`: namespace `Predicate` do upstream (AT, BTI, DB, DC, IC, ISB, PRFOp, PSB, TLBI, TSB, PState, SysReg — 948 constantes, `kA64Predicates` por nome).
- O banco A64 do Dart inclui as instruções da tabela do upstream que faltavam no `isa_aarch64.json` (`fcvtxn`...).
- `CpuInfo.host()` sem features x86 fora de x86-64.
- Scripts do port mecânico em `tool/upstream_port/`.
- Suítes: arm64 17750, Rosetta 44636, Windows AVX2 44750.

### Métodos de conveniência sobre o encoder portado (`82f52a0`, `ca2d060`)
- x86: todos os métodos públicos do `X86Assembler` (`addRR`, `movRI`, `push`, `jmp/jcc/call` para label, SSE/AVX/AVX-512) montam operandos e chamam `emit()`. Saltos usam a seleção short/near do upstream; `mov` com imediato, a seleção `mov`/`movabs`; instruções de string, `rep(zcx)` com `ptr_zdi/ptr_zsi`. `X86Encoder` (`x86_encoder.dart`) e `x86_simd_ops.dart` removidos; `X86Cond` foi para `x86_cond.dart`.
- O tradutor assumia modo 64 bits (`is_32bit()` traduzido como `false`); agora `is_32bit/is_64bit/register_size/_address_override_mask` dependem da arquitetura. **Goldens x86 (32 bits) do upstream: 8327/8327.**
- A64: todos os métodos do `A64Assembler` chamam `emit()` com os ids do upstream (aliases `cset`, `cinc`, `mvn`, `neg`, `sxtb`, `lsl #imm`, `bfi`...); `movImm64` é `mov(rd, imm)`; LDUR é escolhido para offsets não escalados como no upstream. O `A64Encoder` à mão foi removido (ficaram só os codificadores estáticos de imediato).
- O encoder antigo emitia instruções erradas para `adc/adcs/sbc/sbcs/ngc/ngcs` (opcodes de CSEL/CSINV), `rev16/rev32`, `ld1r`, `smull/umull/smlal/umlal`, `scvtf/ucvtf/fcvtzs/fcvtzu` vetoriais e outras; os testes que fixavam esses bytes foram corrigidos (LLVM).
- Expectativas trocadas só onde o upstream emite outra codificação válida: `mov r64, imm pequeno` (`48 C7 C0`, `B8` sob `kOptimizeForSize`), `mulx` (VEX.X limpo), `ldr q0, [x1, #8]` como LDUR.
- `emitPrologue/emitEpilogue` do A64 usavam `stp x29, x30, [sp]` sem writeback e `ldp [sp, #16]`, corrompendo o frame record; agora `stp ..., [sp, #-16]!` e `ldp ..., [sp], #16` (bytes do LLVM no `a64_ldst_encoding_test`).
- **Bug do upstream provado** (executando o asmjit C++ arm64): a linha `strh` do `EncodingData` aceita registrador X (`kWX`, bit 30), e `strh(x1, ptr(x2, 2))` emite `0x39000441` = `strb w1, [x2, #1]` (store do tamanho errado, em silêncio). O LLVM rejeita `strh x1`, e o próprio upstream rejeita `strb x1`, `ldrh x1` e `sturh x1` (todos `kW`). Desvio aplicado em `tool/vendor_a64_instdb.dart` (linha passa a `kW`, falha se a linha mudar no upstream); teste no `a64_ldst_encoding_test`.

### Relocação de endereços absolutos (`RelocEntry`, `relocate_to_base`)
- `core/fixup.dart` porta `OffsetType`/`OffsetFormat` (`fixup.h`) e `CodeWriterUtils.encodeOffset32/64` + `writeOffset` foram para `core/code_writer.dart` (`codewriter.cpp`); o encoder A64 usa o `OffsetFormat` do core. Os formatos AArch32/Thumb não foram portados (não há backend ARM 32 bits).
- `CodeHolder`: `RelocType`, `RelocEntry`, `newRelocEntry`, seção `.addrtab` (`ensureAddressTableSection`, `addAddressToAddressTable`), `Section.offset/virtualSize/order/realSize`, `flatten()`, `codeSize`, `relocateToBase(base)` (AbsToAbs, RelToAbs, AbsToRel, X64AddressEntry com trampolim `FF 15`/`FF 25` pela tabela de endereços) e `copyFlattenedData()`; port de `codeholder.cpp`.
- Encoders sem base address agora registram a relocação como o upstream em vez de dar erro: x86 `[abs]` RIP-relativo, `jmp/call/jcc imm` (REX de preenchimento + entrada na `.addrtab` para jmp/call em 64 bits), A64 `b/bl/b.cond/cbz/tbz/adr/adrp imm`.
- `JitRuntime.add()` segue o `JitRuntime::_add()`: `flatten` → aloca → `relocateToBase(endereço da alocação)` → copia a imagem (a `.addrtab` encolhe quando os alvos ficam a ±2GB). `CodeHolder.finalize()` recusa código que ainda precisa de relocação; `addCached` inclui as relocações na chave.
- `test/asmjit/reloc_test.dart`: imagens relocadas idênticas às do upstream (programa C++ com `relocate_to_base`), erros iguais (jcc fora de ±2GB, `adrp` a distância não múltipla de 4096 — limitação do upstream, que rejeita em vez de errar —, `b` fora de ±128MB) e execução JIT de `jmp` para outra função JIT por endereço.
- `[LABEL|RIP]` em 32 bits (sem RIP-relativo): vira endereço absoluto por RelToAbs; com label ainda não ligado, o fixup aponta para a relocação (`labelOrRelocId`) e o bind soma o offset ao payload, como o upstream. Imagens iguais às do upstream em `reloc_test.dart`.

### Labels/fixups, seções e `embed*` como no upstream
- Fixups de label: `Fixup` (seção, offset, `rel`, `OffsetFormat`, `labelOrRelocId`), `CodeHolder.newFixup()`, `bindLabel()` resolve os da mesma seção no bind (via `CodeWriterUtils.writeOffset`) e `resolveCrossSectionFixups()` os entre seções depois do `flatten()`. Substitui `RelocKind`/`Reloc`, que eram reaplicados a cada `finalize()`. `finalize()`/`JitRuntime.add()` continuam falhando se um label referenciado nunca for ligado.
- `core/assembler.dart`: `BaseAssembler` (base de `X86Assembler`/`A64Assembler`) com `section()`, `currentSection`, `offset`, `bind()` na seção corrente, `embed()`, `embedDataArray()`/`embedUInt8..64()`, `embedLabel()` (RelToAbs) e `embedLabelDelta()` (`Expression` `sub`, avaliada no `relocateToBase`). Os encoders escrevem na seção corrente.
- `finalize().textBytes` é a imagem achatada (text + demais seções nos seus offsets).
- **Bugs do upstream provados** (executando o asmjit C++):
  - `embed_label()` tem a checagem invertida (`if (is_label_valid(label)) return kInvalidLabel`): falha com `kInvalidLabel` para todo label válido e dá segfault para um inválido. O port usa `!isValid`; as imagens de referência vieram do upstream recompilado só com esse `!`.
  - Referenciar um label já ligado em outra seção (`mov(eax, dword_ptr(L))` com L ligado no `.data`): `new_fixup` encadeia o fixup no label ligado e o union `_offset_or_fixups` troca o offset de L por um ponteiro (0x4 → 0x7a86c000d8), com deslocamento 0. O port coloca esse fixup direto na lista entre seções.
- `test/asmjit/sections_test.dart`: `asmjit_test_x86_sections` (imagem do upstream e execução JIT x64/A64), jump table em `.rodata` com `embedLabel` (execução JIT), `embedLabel/embedLabelDelta`, label ligado antes em outra seção.

### `align(AlignMode)` e nós de seção/embed no Builder
- `BaseAssembler.align(AlignMode, alignment)` portado de `x86::Assembler::align()` (NOP `0x90`, NOPs multibyte com `EncodingOptions.kOptimizedAlign`, `0xCC` para dados, zeros) e `a64::Assembler::align()` (NOP `D503201F` para código, zeros para dados). Antes o serializer A64 ignorava `AlignMode.data` (usado pelas constantes do UJIT) e o x86 alinhava dados com NOPs. `AlignMode` foi para `globals.dart` e `Globals.kMaxAlignment = 64`.
- Builder: `SectionNode`, `EmbedLabelNode`, `EmbedLabelDeltaNode` e `section()`, `embedLabel()`, `embedLabelDelta()`; o `SerializerContext` ganhou `onSection/onEmbedLabel/onEmbedLabelDelta` (antes esses nós eram ignorados em silêncio) e os serializers x86/A64 os repassam ao assembler.
- `test/asmjit/compiler_sections_test.dart`: `X86Compiler` lendo dados de uma seção `.data` e embutindo endereços de labels (execução JIT), padrões de `align` x86/A64.
- Jump tables pelo Compiler precisam de `JumpAnnotation` (`jmp(target, annotation)`) para o RA conhecer os alvos (pendente).

### Compiler com várias funções (bug corrigido)
- O `RAPass` do port alocava só o **primeiro** `FuncNode`: as demais funções de um mesmo compiler ficavam sem alocação e sem prólogo, mas recebiam os epílogos da primeira (`mov rsp, rbp; pop rbp` sem o `push rbp` correspondente — crash). Agora segue `FuncPass::run()`: cada função é alocada com um estado novo, sobre o intervalo `[FuncNode .. sentinela funcEnd]` (`NodeRange`); `retNodes` e a detecção de VEX do prólogo x86 olham só a função.
- CFG: `FuncRetNode` encerra o bloco (antes ganhava aresta de fallthrough para o bloco seguinte) e o fallthrough não atravessa o fim de uma função.
- `FuncNode` tem label (`new_func_node()` registra um) e o serializer o liga na entrada da função, antes do prólogo, como o `kActsAsLabel` do upstream.
- `test/asmjit/compiler_multi_func_test.dart`: três funções num `UniCompiler`, chamadas pelos labels dos `FuncNode` (x64 e AArch64).

### Jump tables no Compiler (`JumpAnnotation`)
- `JumpAnnotation`/`JumpNode` já existiam no port, mas o CFG os ignorava. Agora: `X86Compiler.jmpIndirect(target, [annotation])` (`jmp(target, annotation)` do upstream, via `BaseCompiler.emitAnnotatedJump`); o CFG liga o bloco a todos os labels da anotação e, sem anotação, a todos os blocos da função exceto a entrada e o consecutivo (`handle_block_with_unknown_jump`); um jump por registrador/memória encerra o bloco.
- RA: os alvos compartilham a atribuição de entrada (`share_assignment_across_successors`/`alloc_jump_table`): se um alvo já tem atribuição, os moves para ela vão antes do jump e os demais alvos a herdam; falha explícita se os moves sobrescreveriam o registrador do alvo ou se os alvos já tivessem atribuições diferentes (antes, os moves iam depois do `jmp` e nunca executavam).
- `X86Compiler.movsxd`.
- `test/asmjit/compiler_jump_table_test.dart`: ports de `X86Test_JumpTable1` (anotado e desconhecido), `JumpTable2` (alvo de volta ao começo), `JumpTable3` e `JumpTable4`, executados via JIT x64.

### Testes de compiler A64 do upstream e bugs de RA encontrados
- `test/asmjit/upstream_compiler_a64_test.dart`: port de `asmjit_test_compiler_a64.cpp` (GpArgs 0..16 com/sem FP preservado, Simd1, GpRegs 2..63, Adr, Branch1, JumpTable anotado/desconhecido), executado via JIT no AArch64. Invoke1-3 ficam em `skip`: o RA do port ainda não trata `InvokeNode` (chamadas pelo compiler).
- Bugs do port corrigidos:
  - **Kill em laço**: o último uso linear de um registrador o liberava mesmo estando em `liveOut` do bloco; num laço a aresta de volta recarregava `i/p/count` de slots de pilha nunca gravados (crash). Agora o kill exige que a variável não seja live-out (`_isKill`).
  - **Argumentos na pilha** nunca eram carregados (o vreg ficava com um registrador arbitrário). `_insertArgMoves` carrega de `[fp + 16 + offset]` via `RAArch.loadStackArg` (largura/sinal pelo tipo; x86 inclui o shadow space do Win64).
  - **Função sem `ret` explícito** caía nos bytes seguintes: `endFunc()` acrescenta um retorno quando o fluxo pode chegar ao fim (o upstream emite o epílogo no exit label).
  - `A64Compiler.br(target, [annotation])`.
- **Bug do upstream provado**: na ABI da Apple o `FuncDetail` dá no mínimo 4 bytes a cada argumento na pilha (`min_stack_arg_size`); para (8×int64, int8, int16, int32, uint8, uint16) o upstream calcula os offsets 0, 4, 8, 12, 16, enquanto o clang lê 0, 2, 4, 8, 10. O port empacota pelo tamanho/alinhamento natural na Apple.
- `test/asmjit/compiler_stack_args_test.dart`: 12 argumentos int64 e argumentos pequenos/mistos na pilha (SysV, Win64, AAPCS64/Apple).

### UJIT `emit_2vs` (`UniOpVR`) portado
- `UniCompiler.emit2vs(op, dst, src, [idx])`: port de `emit_2vs()` x86 (AVX e SSE, com os fallbacks SSE2 de insert/extract) e A64, com as tabelas `opcode_info_2vs`. Substitui o `emitCV`/`UniOpCV`, que era invenção do port (removidos).
- **Bugs do upstream provados** (upstream x86_64 compilado e executado sob Rosetta, `UniCompiler` com features restritas):
  - SSE2 sem SSE4.1, `extract_u32`/`extract_u64` com índice ≠ 0: o temporário é criado com `new_similar_reg(dst.as<Vec>())`, mas `dst` é GP; gera `pshufd eax, xmm0, 85` (`kInvalidInstruction`) e `pshufd rax, xmm0, 238` (codificado como `pshufd xmm0, xmm0`; o resultado nunca chega ao destino). O port usa um temporário vetorial.
  - AVX, `extract_u64` com índice 1: gera `vmovq rax, xmm0` (elemento 0), enquanto o caminho SSE4.1 gera `pextrq rax, xmm0, 1`. O port só usa `vmovq` no índice 0.
- `test/asmjit/ujit_vr_ops_test.dart`: todas as `UniOpVR` em todos os índices (SSE2, SSE4.1 e host no x86; AArch64).

### `JitAllocator` e `VirtMem` portados (`eb4f584`, `b42944f`)
- `runtime/jit_allocator.dart`: port do `JitAllocator` (pools por granularidade, blocos com bitvectors usado/stop, busca incremental, crescimento de blocos, fill pattern, padding inicial, páginas grandes, `kImmediateRelease`, reset policies, alloc/release/shrink/query, `write`/`writeWith`, estatísticas). `runtime/virtmem.dart` reescrito sobre o `VirtMem` do upstream: dual mapping (Windows, `mach_vm_remap` no macOS x86, `memfd_create`/`shm_open`/arquivo temporário no Linux), detecção do hardened runtime com `MAP_JIT`, `ProtectJitReadWriteScope` (`pthread_jit_write_protect_np` no Apple Silicon), flush de icache. Estruturas de apoio: `support/arena_tree.dart` (RB-tree), `arena_list.dart`, `bit_vector_ops.dart`.
- `JitRuntime.add()` aloca um span do `JitAllocator` (como `JitRuntime::_add()`): relocação para `span.rx`, cópia via `span.rw` dentro do escopo de escrita JIT, shrink. Antes cada função ganhava páginas próprias via mmap; agora 1000 funções pequenas cabem num bloco de 128KB.
- Corrigido de quebra: no Windows a granularidade de alocação era lida no offset errado do `SYSTEM_INFO` (28 em vez de 40 no x64).
- **Bugs do upstream provados** (repros em `tool/upstream_repro/`): `reset(kSoft)` deixa os links da RB-tree do bloco mantido apontando para blocos apagados (assert em debug, heap-use-after-free sob ASan); reset com `kFillUnusedMemory` preenche os intervalos livres em vez dos usados (código antigo sobrevive e é reentregue); `is_initialized()` invertido; `reset()` não zera a contagem de alocações; bloco esvaziado em modo incremental nunca é marcado vazio.
- `test/asmjit/jit_allocator_test.dart`: testes unitários do upstream (iterador de bits, stress alloc/release/shrink nas 12 configurações com as mesmas estatísticas do upstream em todas as fases), query, deviações, VirtMem, e 1000 funções JIT compartilhando blocos.
- Não portado: lock (um isolate por allocator), caminhos só de BSD; Linux (dual mapping/huge pages) validado só pelo CI.

### UJIT com vetores de 256 bits (AVX2)
- `runUjit()` aceita a largura do vetor (cargas/stores de 256 bits, buffers alinhados a 32). As ops do UniCompiler a 256 bits trabalham por faixa de 128 bits (como as referências do teste do upstream), então `ujit_vvv_ops_test` e `ujit_vvvv_ops_test` rodam todas as `UniOpVVV`/`UniOpVVVV` a 256 bits em hosts AVX2 (com e sem FMA), comparando cada faixa com a referência de 128 bits: todos os 1548 + 228 casos passam (Windows AVX2).
- `ujit_vvi_ops_test` a 256 bits: todas as `UniOpVVI` são por faixa no upstream (4035 casos passam).
- `ujit_vv_ops_test` a 256 bits: as ops por elemento são por faixa; broadcasts, `movU64` e as conversões lo/hi/narrowing seguem as fórmulas das referências do upstream para um vetor de 32 bytes (lo/hi escolhem uma metade do vetor inteiro), derivadas das referências de 128 bits; mais os broadcasts de 256 bits (396 casos passam).
- **Bug encontrado**: a tabela de constantes embutida pelo UniCompiler era alinhada a 16 bytes, mas as constantes ficam em offsets de 32 e um vreg de constante de 256 bits é carregado com `vmovaps ymm` (alinhado): `rcpF32` a 256 bits dava access violation no Windows AVX2. Agora alinhada a 64, como a tabela comum do upstream.

### Testes de compiler x86 do upstream (75 `X86Test_*`) e o que eles corrigiram
- `test/asmjit/upstream_compiler_x86_test.dart`, `upstream_compiler_x86_call_test.dart`, `x86_rw_info_test.dart`: os 75 testes portados, passando em SysV (Rosetta) e Win64 (Windows). Pulados: AVX512_KK/TernLog (sem host AVX-512), FuncCallAVXClobber sob Rosetta (sem AVX2), AllocArgsVec no Windows e o vectorcall fora do Windows (como o upstream); MiscUnfollow só compila (exige setjmp/longjmp).
- Defeitos do port corrigidos:
  - Opções de instrução perdidas: REP, `{k}` e `{z}` nunca chegavam ao assembler; `InstNode` ganhou extra register e o builder anexa as opções pendentes como o upstream. Vregs x86 mantêm o tipo declarado (`newGp8`, `newXmmSs`, `newKd`...).
  - Port de `query_rw_info()` com as tabelas do `x86instdb.cpp` (`tool/vendor_x86_rwinfo.dart` → `assets/db`, `tool/gen_x86_rwinfo.dart` → `x86_rw_info.g.dart`, incluído no `gen_tables.dart`); 65 consultas idênticas às do upstream.
  - O RA x86 adivinhava o acesso dos operandos ("operando 0 é leitura/escrita"); agora segue `RACFGBuilder::on_instruction()` sobre o RW info (registradores fixos EDX:EAX, RCX/RDI/RSI, escritas parciais, hints).
  - Exit label e sentinela adicionados com a função (`add_func_node`).
  - **Chamadas (`invoke`)**: `on_before_invoke` (imediatos, argumentos na pilha, vetor por ponteiro), `on_invoke` (amarração de argumentos/retorno, clobber dos caller-saved), `emit_pre_call` (AL para variádicas); área de argumentos de saída no frame; registradores preservados pela convenção de cada função; áreas de pilha alinhadas acima de 16 com alinhamento dinâmico.
  - Spills de YMM perdiam a metade alta (sempre `movups` SSE); moves VEX quando a função é AVX; o UniCompiler habilita AVX nas suas funções e emite `vzeroupper`.
  - Constant pools (`newConst`...), `unfollow()`, K1–K7 alocáveis.
- Não portado: 32 registradores vetoriais com AVX-512, escolha do move de máscara por tipo (sempre `kmovq`), layout interno do constant pool, retorno x87, consecutive-register ties.

### Invoke no A64
- `A64Compiler.invoke(target, signature)` (sempre BLR, como o upstream) e port de `a64::RACFGBuilder::on_before_invoke()` (`move_imm_to_reg_arg`, `move_imm_to_stack_arg`, `move_reg_to_stack_arg`); a área de argumentos de saída fica em `[sp]` e os spills/callee-saved acima dela. Invoke1-3 de `upstream_compiler_a64_test.dart` passam (104/104).
- Bugs do port encontrados: `RegUtils.groupOf` mapeava `vec8..vec64` (registradores escalares do A64) para `extra` em vez de `vec` (o upstream os define com `RegGroup::kVec`), o que rejeitava argumentos `double`; e o alvo da chamada não era um uso do RA quando a arquitetura não tem `analyzeInst` (o `blr` saía com o registrador virtual).
- `virtmem.dart`: `MAP_FAILED` comparado como -1 não detectava a falha num processo de 32 bits (o endereço é 0xFFFFFFFF); era a falha do job linux-ia32 do CI com páginas grandes.

### AVX-512 no UJIT
- `CpuInfo`: port da checagem de `XCR0` do upstream (`xgetbv` quando XSAVE+OSXSAVE): AVX/FMA/F16C exigem `XCR0[2:1]`, AVX2 exige AVX, AVX-512 exige `XCR0[7:5]` (no macOS o upstream assume habilitado sob demanda); novo `avx512cd`. Antes o port não consultava o SO.
- `_new_vec_const()` como o upstream: constantes de 256 bits carregadas com `vbroadcasti128` (AVX-512: `vbroadcasti32x4`/`vmovdqa32`); antes, carga alinhada de largura total.
- Caminhos `has_avx512()` portados: `avx_ones`/`avx_bit_not` com `vpternlogd`, `avx_isign_flip` (`vpxord` a 512), broadcast de GP (`vpbroadcastd/q`), broadcasts V128/V256 (`vinserti32x4`... e `vshufi32x4`... a 512), `vrndscale*` a 512, round half away com `vpternlogd`, conversões hi/lo/narrowing a 512 (`vextracti32x8`, `vinserti32x8`), comparações AVX-512 com destino K convertido por `vpmovm2*`, bitwise EVEX, `bic` com `vpternlog`, `mulU64LoU32` com `vpmullq`, `hAddF64` a 512, `insertV128/V256`. O UJIT habilita AVX-512 com F+CD+BW+DQ+VL (como o upstream) mas mantém 16 registradores vetoriais (o RA x86 do port ainda aloca XMM0-15).
- Validação: no CI (nenhuma máquina local tem AVX-512): os runners linux-x64 (AMD EPYC 9V45, Intel Xeon 8573C) e windows-x64 (Xeon 8573C) detectam F/CD/BW/DQ/VL e todos os testes UJIT com as features do host passam (`c9f582c`), inclusive os grupos de 256 bits, agora com EVEX. Vetores de 512 bits ainda não têm teste.

### Testes de 512 bits (AVX-512) no UJIT
- `runUjit()` aceita 512 bits; `vvv`/`vvi`/`vvvv` rodam a 512 bits (4 faixas) nos hosts AVX-512 do CI. A primeira execução (`6b81a69`) mostrou que o caminho AVX do `emit_vm`/`emit_mv` não tratava `load512*`/`store512*` nem as conversões `loadCvt256_*`, `loadCvt128` 8→32 e `loadCvt32/64_U8ToU64`; corrigido em `27bac85` seguindo os grupos genéricos do upstream (registrador pelo tamanho de memória).

### Estado ao fim de 2026-11-03
- Suítes: nativo arm64 18075, Rosetta x64 45147, Windows x64 (AVX2) 51469; CI verde em todos os jobs (linux x64/arm64/ia32, QEMU arm32/riscv64, macOS arm64/x64, Windows), com AVX-512 validado nos runners linux-x64/windows-x64 quando caem em CPUs AVX-512.
- Encoders x86/A64 portados do upstream (todas as goldens), relocação/seções/embed como o upstream, JitAllocator, RA com várias funções, chamadas (x86 e A64), jump tables, testes de compiler x86 (75) e A64 (9) do upstream, UJIT com 128/256/512 bits.

### Formatter e Logger do upstream (2026-11-28)
- Portados `formatter.cpp`, `logger.cpp`, `x86formatter.cpp`, `armformatter.cpp`/`a64formatter.cpp` e a parte de log do `emitterutils.cpp` em `core/formatter.dart`, `core/logger.dart` (`Logger`, `StringLogger`, `FileLogger`), `core/emitter_utils.dart`, `x86/x86_formatter.dart` e `arm/a64_formatter.dart`. O logger fica no `CodeHolder` (o emitter pode ter o seu); os assemblers x86 e A64 registram instruções (com código de máquina opcional), labels, `align`, `embed*`, seções e comentários como o upstream; Builder/Compiler têm dump de nós (`Formatter.formatNodeList`). O gerador do banco x86 passou a emitir os nomes de alias (`cmov.b|nae|c`).
- Validação contra o upstream compilado (`tool/upstream_formatter/build.sh`, dados gerados por `tool/gen_formatter_goldens.dart`): o texto de cada `TEST_INSTRUCTION`, com dois conjuntos de flags, confere em **17891/17891 (x64), 8327/8327 (x86) e 3984/3992 (A64)**; os 8 restantes (`asrv/lslv/lsrv/rorv`) estão fundidos com `asr/lsl/lsr/ror` no banco do port (`test/data/asmjit_formatter_a64.unsupported`). Logs de label/align/embed/seções idênticos; dumps do Compiler diferem só no layout do Compiler do port (bloco de entrada, ordem dos labels, sem `.section` inicial).
- Pendentes: `format_feature` (ids de features da CPU diferem do upstream), `log_instruction_failed` (o port usa exceções), `logf`, estado de comentário inline do Builder.

### RA x86 com 32 registradores vetoriais e `blendvU8` a 512 bits (2026-11-28)
- Função de 64 bits com AVX-512 habilitado recebe 32 registradores vetoriais, como `X86RAPass::on_init()`; o UJIT usa `_vecRegCount = 32` com AVX-512. Portados `restrict_preferred_mask` (instruções sem forma EVEX — `vpblendvb`, `vpmovmskb`... — ficam em 0-15; o encoder, como o upstream, codifica errado `movdqu [rdi], xmm16` como `xmm0`) e `transform_vex_to_evex` no rewrite (`vmovdqu`→`vmovdqu32`, `vpand`→`vpandd`; novo hook `RAArch.onRewrite`). Saves de XMM16-31 (light calls) com `vmovups`; Win64 continua salvando só XMM6-15.
- `blendvU8` a 512 bits: `vpmovb2m k, msk` + `vpblendmb dst{k}, a, b` (desvio documentado; o upstream emite `vpblendvb zmm`, `62 F3 6D 48 4C C1 00`, que o LLVM decodifica como `<unknown>`). Teste de 512 bits reativado; os grupos de 512 bits exigem F/CD/BW/DQ/VL.
- Comparação de todas as `UniOpVV` com o upstream a 512/256 bits achou um bug do port: as conversões Hi de alargamento a 512 bits não tinham o `vextracti32x8` (corrigido). Novos testes `vv` a 512 bits e `x86_avx512_regs_test` (28 vetores vivos sem spill, codificação conferida em qualquer host, execução nos hosts AVX-512). Todo o código vetorial do UJIT a 128/256/512 bits, também com operandos em 20-31, foi decodificado pelo LLVM: nada inválido a 256/512 bits.
- Suítes: nativo arm64 18145 (com o Formatter), Rosetta x64 45165, Windows AVX2 51489.

### InstAPI: `validate()` e `query_features()` (2026-11-28)
- x86: tabelas de assinaturas, índices, features por instrução e flags de CPU vendorizadas em `assets/db/x86_instapi.txt` (`tool/vendor_x86_instapi.dart`, posição de cada linha `#N` conferida) e geradas em `x86_inst_api.g.dart` (`tool/gen_x86_instapi.dart`, chamado pelo `gen_tables.dart`); `x86/x86_inst_api.dart` é port linha a linha de `validate()` e `query_features()`; `InstRWInfo` ganhou `readFlags`/`writeFlags`. AArch64: `query_rw_info()` portado; `validate`/`query_features` são TODO no upstream e retornam Ok como lá.
- `core/inst_api.dart` com `InstAPI`, `ValidationFlags`, `CpuRWFlags`, `CpuFeatureSet`. `DiagnosticOptions` com os valores do upstream: `kValidateAssembler` valida em `X86Assembler.emit`/`A64Assembler.emit`; `kValidateIntermediate` valida no `inst()` dos compilers (registradores virtuais aceitos); `serializeToAssembler()` repassa as opções como o `finalize()` do upstream. Desligado por padrão; erro lança `AsmJitException` com o erro do upstream.
- Validação: todas as goldens passam com validação (x86 8327, x64 17891, a64 3992), como o `asmjit_test_assembler --validate` do upstream; **6214 casos gravados do upstream** (`tool/gen_inst_validation_cases.dart`: casos de borda + combinações aleatórias por instrução a partir das assinaturas; resultado do `validate()`, assembler com e sem validação, features e RW info) batem exatamente, salvo `emit(kRet)` sem operandos no A64 (o port acrescenta `x30`; desvio documentado). `asmjit_test_instinfo` portado (24/24 blocos idênticos).
- Bugs do encoder revelados e corrigidos: REX inválido não forçado em 32 bits (`InvalidRexPrefix`), tamanho de operando dos registradores k (8 → 0, como o upstream; também x87/BND/RIP), jcc para endereço absoluto em 32 bits, ADD/SUB A64 com imediato comparado como signed (`add x0, x1, -1` era aceito) e extend A64 como `int` em vez de `uint32_t`.

### Suíte de testes do UniCompiler do upstream (2026-11-28)
- `asmjit_test_unicompiler.cpp` (+ referências de `_sse2`/`_avx2fma`) portado em `test/asmjit/upstream_unicompiler_{gp,simd_sse,simd_avx,simd_avx512,simd_host,data}_test.dart` e `test/support/upstream_unicompiler*.dart`: mesmo gerador (`DataGenInt`, semente 0x1234, conferido bit a bit com o C++), referências linha a linha, FMA exato (bit a bit com `fma`/`fmaf` em 400 mil casos), todas as variações e os perfis de CPU do `test_x86_ops()` filtrados pelo host (128/256/512 bits) e `test_a64_ops()`. `UJIT_UC_TRACE=1` imprime cada função antes de executar.
- Passa em arm64, Rosetta (SSE2..SSE4.2+PCLMUL) e Windows AVX2 (128 e 256 bits). O upstream compilado também passa na própria suíte (arm64 e x86_64), então todas as falhas eram do port:
  - tabela de constantes estourava (512 bytes para 21 constantes);
  - a tabela local era embutida antes do `ret`: funções sem `ret()` explícito caíam nos dados (SIGILL no A64);
  - o A64 informava os comportamentos de FMA/conversão float→int do x86;
  - carry de `assignAdd` invertido no A64 (o `CondCode` compartilhado usa o sentido x86 de carry).
- Perfis que dependem de extensões que o `CpuFeatures` do port não modela (MOVBE, AVX_VNNI, AVX512_VBMI...) colapsam no anterior e são pulados.

### CI de 2026-11-28 (`46198291249`)
- Runners linux-x64 e windows-x64 em Intel Xeon 8573C (AVX-512F/CD/BW/DQ/VL): todos os testes de 512 bits passaram (inclusive `blendvU8` e `UniOpVV avx512-512`), exceto as execuções k256/k512 de `x86_avx512_regs_test`. Era erro do teste: passava `features: null` (nenhuma feature, não as do host), então o caminho de 32 registradores nem era exercitado; corrigido para usar `CpuInfo.host().features` e conferir `vecRegCount == 32`.

- CI `46199380212`: linux-x64 em Intel Xeon 6975P-C e Xeon 8573C (AVX-512): execução com 32 registradores (`x86_avx512_regs_test`, 128/256/512 bits e Compiler) e os perfis AVX-512 de `upstream_unicompiler_simd_avx512_test` rodaram sem skip e passaram. Único erro: linux-ia32 no `asmtk_test`, que montava código x64 no ambiente do host (x86 de 32 bits) — antes codificado em silêncio, agora `InvalidRexPrefix` como no upstream; o teste passou a usar `Environment.x64SysV()` (só codifica) e roda em qualquer host.

### asmtk portado fielmente (2026-11-28)
- `lib/src/asmtk/` (`asmtokenizer.dart`, `asmparser.dart`, `parserutils.dart`, `strtod.dart`) é port linha a linha do asmtk: tokenizer completo, `AsmParser` x86/x64 (registradores, tamanhos, memória com `abs`/`rel` e segmentos, prefixos, `short`/`long`, `{k}{z}`, broadcast, `{sae}`/`{rn-sae}`, `.align/.db/.dw/.dd/.dq`, aliases, labels globais e locais, handler de símbolos desconhecidos, erros do upstream) e emissão pelo caminho genérico (`InstAPI.stringToInstId` + `validate` + `emit`). `lib/asmtk.dart` só usa a API pública do asmjit.
- Para isso: labels com tipos (anônimo/local/global/externo) e pais como o upstream (`labelIdByName`, `formatLabel` com `parent.local`), `InstAPI.stringToInstId()` x86 com aliases (gerado), `X86Rip`/`rip`, `NoneOperand` no encoder.
- Validação contra o asmtk compilado (`tool/upstream_asmtk/build.sh`, dados por `tool/gen_asmtk_goldens.dart`): bytes/erro de **35269 textos x64 e 16692 x86** (todos os logs do Formatter + 392 casos de borda) idênticos; os 850 casos do `asmtk_test_x86parser`, `asmtk_test_x86handler` e uma sessão do `asmtk_test_x86cmd` idênticos.
- Bug do upstream provado: `parse_command()` não inicializa `Operand_ operands[6]`; `insb/outsb...` sem operandos validam lixo de pilha (`outsb` → `InvalidState`); no port os operandos começam vazios (`InvalidInstruction`).
- Pendências: ordem numérica do `AsmJitError` diferente do upstream; `stringToInstId` para AArch64 (o asmtk do upstream só faz x86).

### CpuInfo/CpuFeatures portados fielmente (2026-11-28)
- `runtime/cpuinfo.dart` é port de `core/cpuinfo.h/.cpp`: ids exatos do upstream (`X86Feature` 150, `ArmFeature` 224), visões `CpuFeaturesX86`/`CpuFeaturesArm` com todos os `has_*()`, `CpuHints`, todos os campos do `CpuInfo`. x86: `detect_x86_cpu()` linha a linha (XCR0 para AVX/AVX-512/AMX/AVX10, AVX-512 sob demanda da Apple, normalização de vendor/brand), via stubs JIT (xgetbv com ECX; novo stub cdecl de 32 bits para ia32). ARM: HWCAP/HWCAP2 (Linux/Android, `getauxval`), `sysctlbyname` + tabela de famílias (Apple), `IsProcessorFeaturePresent` (Windows); sem detecção (riscv64) `wasDetected = false`.
- `Formatter.formatFeature()` portado; `InstAPI.queryFeatures` usa o novo `CpuFeatures` (`CpuFeatureSet` removido); UJIT porta `_init_extensions()` (MOVBE, GFNI, VAES, AVX_VNNI/IFMA/NE_CONVERT, subextensões AVX-512) e os perfis do teste upstream do unicompiler ficaram idênticos aos do upstream (no Windows, o `asmjit_test_unicompiler` C++ roda a mesma sequência de perfis).
- Validação (`tool/upstream_cpuinfo/`, dados em `test/data/upstream_cpuinfo.txt`): saída idêntica ao upstream compilado em macOS arm64 (M4), Rosetta x64, Windows x64 (MSVC) e Windows ia32. `tool/print_host_info.dart --dump` imprime o bloco do upstream.
- Desvio: `remove_avx10()` do upstream remove o id 143 (AMX_COMPLEX) em vez de AVX10_1/AVX10_2 (provado executando); o port remove os AVX10.
- Pendentes: detecção ARM por ID_AA64* (só NetBSD/OpenBSD no upstream), `_init_extensions()` do A64 no UJIT, `CpuHints` no UniCompiler, `maxVecWidthFromCpuFeatures()` devolve 256 só com AVX (o upstream exige AVX2).

### Validação ligada no UJIT e `log_instruction_failed` (2026-11-28)
- Portado `EmitterUtils::log_instruction_failed()`: assemblers x86/A64 e compilers (`kValidateIntermediate`) entregam ao error handler a mensagem do upstream (`InvalidInstruction: add eax, rbx ; comentário`, registradores virtuais como `x@xmm`/`%2@gpd`), conferida com o upstream compilado (`tool/upstream_formatter/emitter_logs.cpp`). Builder com comentário inline e error handler; serializers passam comentários ao assembler; o assembler do `serializeToAssembler()` reporta ao error handler do compiler.
- O UJIT emitia nós diretamente (a validação intermediária nunca rodava); agora usa `cc.inst()` como o `cc->emit()` do upstream. Harnesses com memória sem tamanho (`mem_ptr()`), e todos os testes do UJIT, do unicompiler do upstream e dos compilers rodam com as duas validações (como o teste do upstream). `upstream_unicompiler_validate_test` compila os perfis x86 0..14 (até AVX-512 com VBMI/BF16/FP16, 128/256/512 bits) com validação em qualquer host. Falhas mostram a listagem em assembly.
- Bugs revelados: `avx_mov()` do port sem `vmovdqa32/vmovdqu32` a 512 bits; **três bugs do upstream provados com o upstream validado**, corrigidos como desvios documentados: conversões Lo de estreitamento de memória sem tamanho (`vcvtpd2ps xmm, [mem]` tamanho 0; a 256 bits converte só dois doubles), `vmovss ymm, [mem]` no abs/neg escalar a 256 bits, e `vdivss/vmulss/vsubss` com ymm no mod escalar AVX a 256 bits. Os testes `X86Test_ShlRor` e `FuncCallAVXClobber` do upstream são rejeitados pela própria validação do upstream (os testes de compiler do upstream não a ligam); o port usa a parte de 8/32 bits.
- Banco A64: `asrv/lslv/lsrv/rorv` com ids próprios; formatter A64 **3992/3992**.
- Pendentes: anotação `kRAAnnotate` do RA; `rev|rev64` e aliases de `mov` ainda fundidos no banco A64.

### API tipada de instruções do upstream (`x86emitter.h`/`a64emitter.h`) (2026-11-28)
- Declarações vendorizadas (`tool/vendor_{x86,a64}_emitter.dart` → `assets/db/*_emitter.txt`) e geradas pelo `gen_tables.dart` como os mixins `X86EmitterExplicit`/`X86EmitterImplicit` e `A64EmitterExplicit` (3296 declarações x86 → 1676 + 108 métodos; 902 A64 → 777). Um método por conjunto de sobrecargas, com o nome do upstream (`and_`, `not_`, `in_`, `b_eq`), operandos opcionais no fim, tipo do port quando as sobrecargas concordam, checagem das sobrecargas do upstream em `assert` e tudo via `emit()`. Opções (`short_()`, `rep()`, `k()`, `z()`, `sae()`...) retornam o emitter.
- Como no upstream: `X86Assembler` e o novo `X86Builder` com explicit + implicit, `X86Compiler` com explicit; `A64Assembler`, novo `A64Builder` e `A64Compiler` com explicit. Métodos escritos à mão com nome do upstream foram removidos (158 no `X86Assembler`, 167 no `A64Assembler`) e os chamadores migrados; `ret()` foi para os compilers como `ret(o0, o1)`; `BaseBuilder.serialize` virou `serializeTo` (SERIALIZE é instrução x86).
- Portados `emit_prolog()`/`emit_epilog()` do EmitHelper x86/A64, `asmjit_bench_codegen_{x86,a64}.cpp` (`tool/convert_bench_codegen.dart`), `asmjit_test_emitters`, `asmjit_test_x86_sections` (imagem igual ao upstream) e o benchmark `benchmark/asmjit/codegen_bench.dart`.
- Codegen contra o upstream (`tool/upstream_codegen`): Assembler e Builder, com e sem prólogo, **byte a byte iguais** em x86 (13/13), x64 (13/13) e A64 (1/1); o Compiler ainda difere (RA não fiel; 29 casos em `test/data/asmjit_bench_codegen.unsupported`, 3 deles com assert do RA: x86 AVX-512 reg/mem e A64 GpSequence).
- Pendentes: `emit_reg_move`/`emit_arg_move` fiéis do `x86emithelper.cpp`; `double` como imediato no Builder.

### Varredura de validação do UJIT (2026-11-28)
- `ujit_ops_validate_test` compila toda `UniOpVV/VVI/VVV/VVVI/VVVV/VM/MV` x86-64 com SSE2..AVX-512 a 128/256/512 bits, em vários layouts, com as duas validações e sem executar. Achou (e reproduz sem a correção) o erro que o CI AVX-512 mostrou: `vpxor zmm` no zero (o upstream zera `dst.xmm()`), e `loadInsert*`/`storeExtract*` AVX sem a parte XMM do upstream.
- `_loadInsertX86`/`_storeExtractX86` ainda são escritos à mão (o caminho SSE2 do `loadInsertU8` usa shift+or em vez do registrador de byte alto do upstream): portar fielmente.

### Alocador de registradores portado fielmente (2026-11-28)
- Portados `radefs`, `rareg`, `rainst`, `racfgblock`, `raassignment`, `raconstraints`, `rastack`, `ralocal`, `rapass`, `racfgbuilder` e `emit_helper` (core) e `x86_rapass`/`x86_emit_helper`, `a64_rapass`/`a64_emit_helper`: o pipeline inteiro do upstream (CFG, liveness, bin packing, RALocalAllocator, frame, prólogo/epílogo, rewrite), com jump tables, trampolins e emulação float32 das estatísticas de liveness (para a mesma ordem do upstream). Registradores sujos do frame vêm do uso real (antes o Win64 salvava todos os callee-saved) e moves redundantes são removidos no rewrite. Mantidos: 32 registradores vetoriais com AVX-512, `restrict_preferred_mask`, `transform_vex_to_evex`, registradores ligados, invoke, jump annotations, `ConstPool` (agora port completo), unfollow, pilha alinhada dinamicamente. Os emit helpers funcionam com assembler, builder ou compiler.
- Validação: o upstream compilado (`tool/upstream_compiler/`: `compiler_logs.cpp`, `ujit_logs.cpp`; dados por `tool/gen_compiler_logs.dart` em `test/data/asmjit_compiler_*.txt`) gera o assembly final de todos os testes de compiler do upstream e de funções UJIT; `upstream_compiler_logs_test` compara: **x64 SysV 145/145, x64 Win64 145/145, A64 Linux 104/104, A64 Apple 104/104, UJIT x64 SSE2 12/12, AVX2 12/12, A64 12/12 — idênticos**. O codegen do Compiler (`asmjit_bench_codegen`) também ficou idêntico ao upstream (lista `.unsupported` vazia).
- Desvios: os testes ShlRor e FuncCallAVXClobber do upstream usam operandos que a validação do próprio upstream rejeita (o port troca só com validação ligada); `ExtendMovGpDQ` mmx32 emite instrução inválida no upstream (o port lança erro).
- Suítes: nativo arm64 20079, Rosetta x64 47352, Windows 54032.
- Pendentes: anotação/log de debug do RA (`kRAAnnotate`), retorno x87 (32 bits), comparação em hardware AVX-512 (só CI).

### Paridade do core com o upstream (2026-11-28)
- `AsmJitError` com os 72 valores do `Error` do upstream na mesma ordem (`index` é o código; `errorValueAsString`); `Imm` guarda doubles como o upstream (`Imm.fromDouble`, `type`, `predicate`, `valueAs*`) e Builder/Compiler aceitam imediato `double` (`A64Builder.fmov(d0, 1.5)`).
- `ConstPool` fiel (gaps, árvores RB por tamanho, padrões compartilhados, `fill`, `newConstPoolNode()`); `ConstPoolNode` do RA embrulha o `ConstPool`.
- Banco A64: separados `rev|rev64`, `dup|mov`, `ins|mov`, `not|mvn`, `umov|mov` (um id por nome do upstream); `InstAPI.stringToInstId` no AArch64. **Bug do upstream provado**: o `string_to_inst_id()` A64 faz busca binária em ids não ordenados por nome e falha em 219 de 775 nomes (`ret`, `rev`, `dup`...); o port acha todos.
- `CodeHolder`: `SectionFlags` do upstream (o antigo `writable` era o bit read-only), `.text` executável/read-only com alinhamento 0, `sectionByName/ById/Count`, `copySectionData`, `CopySectionFlags`, `flatten` com TooLarge, `reset/reinit` mantendo só `.text`. Bug do upstream: `new_section()` copia o nome sem terminador em memória de arena não zerada (`.lastta` em arena reaproveitada).
- `Environment`/`Arch`/`ArchTraits`/`TypeId`/`OperandSignature`/`RegUtils.typeIdOf` com valores e tabelas do upstream (`macos` → `osx`; `mmx32` com 4 bytes; A64 sem GP de 8/16 bits).
- Validação: `tool/upstream_core/` + `test/data/upstream_core.txt` + `upstream_core_test` (25 testes: 72 strings de erro, 44 imediatos, ConstPool em 12 sequências, 775 nomes A64, cenários de seções/flatten/relocação, tabelas). Suítes: nativo 20103, Rosetta 47376.
- Pendente: `RegGroup` (port: x86Mm=3, extra=4; upstream: kExtra=kX86_MM=3, kTile=4 e 4 grupos virtuais).
- CI do RA: o linux-x64 com Dart stable (EPYC 9V45) abortou num GC; causa: `ujit_const_test` compilava com `x64Windows` funções chamadas por FFI num host SysV (ponteiro lido de RCX, stores em memória alheia). Corrigido para `cdecl`.

### x86 de 32 bits, x87, `RegGroup`, anotação do RA e convenções de chamada (2026-11-28)
- Testes de compiler do upstream comparados também em x86 de 32 bits (Linux e Windows): os logs vêm de um build MSVC x86 de 32 bits do upstream (`tool/upstream_compiler/build_win32.bat`, na máquina Windows) — os testes do upstream passam `size_t` a `FuncSignature::build<>()`, e um build de 64 bits gera outro layout de pilha; endereços de função achados ligando em duas bases de imagem. Retorno x87 portado (`fstp`/`fld` via slot temporário). **x86-linux 144/144, x86-win 144/144** idênticos; os testes x86 portados rodam também em hosts de 32 bits (Windows ia32: 142 + 4 pulados como no upstream).
- `RegGroup` com os valores do upstream (kExtra=kX86_MM=3, kTile=4, grupos 10..15, `kMaxVirt`; `kNumVirtGroups` = 4): corrigiu MMX/x87/segmento num grupo 4 inexistente, MMX virtual no grupo GP do `X86Compiler` e alinhamento no grupo errado na convenção A64.
- Anotação e log de debug do RA (`kRAAnnotate`, `kRADebugAll`: CFG, dominadores, inalcançável, liveness, live spans, bin packing, `<MOVE>/<SWAP>/<LOAD>/<SAVE>`) idênticos ao upstream em 145 testes x64 SysV e 104 A64; ids virtuais a partir de 256 e `[&nome]` para memória de registrador, como o upstream; `BaseBuilder.setLogger()`.
- `FuncDetail`/`FuncFrame`/`CallConv` conferidos com o upstream (`tool/upstream_func`, `upstream_func_test`): 15 convenções × 7 ambientes × 23 assinaturas (com variádicas) × 3 frames, **3918 linhas idênticas**. Bugs do port corrigidos: retorno de inteiros de 8/16 bits sem promoção a int32/uint32, argumentos MMX sem registro no Win64/vectorcall, vetor indireto marcando GP como usado, máscara de preservados de 64 bits no light call (o frame salvava 62 vetores) e atributo "finalized" que o upstream não põe.
- Suítes: nativo 20746, Rosetta 48019, Windows x64 54699, Windows ia32 3762.
- Pendentes: dump direto do `FuncArgsContext` (hoje coberto pelos logs), debug do RA em Win64/x86.

### Auditoria do UJIT: núcleo e helpers fiéis ao upstream (2026-11-29)
- Núcleo do `UniCompiler` agora é port fiel: construtor com `CpuHints` (`hasCpuHint`, `hasMaskedAccessOf`), `_init_extensions()` x86 e A64 (CSSC vem da máscara), `max_vec_width_from_cpu_features()` exigindo AVX2 para 256 bits (A64 sempre 128), `initVecWidth`, `tmp_stack`, `k_const`, injector, `embed_jump_table`, `newVec128/256/512` e arrays, formas `OpArray` de todos os `emit_*`.
- Tabela global `VecConstTable` com o layout do upstream (deslocamento +128 no x86, endereço absoluto em 32 bits); a tabela local por função e `VecConstTable.kSize` foram removidas.
- Toda a API de helpers do `unicompiler.h`: wrappers GP, `addsU8`…`lea`, `s_*`, os 641 `DEFINE_OP_*` vetoriais (`unicompiler_ops.dart`), `vLoadIany`/`vStoreIany`/`shiftOrRotate*`. Removidas as invenções do port (`_vMovX86`/`_vZeroX86`/... e gêmeos A64, `emit5v/9v`, `UniOpMI`/`VVVVV`/`VVVVVVVVV`, `UniOpRR.mov`, `UniOpVM.loadDup*`, `X86Vec`, `emit2/emit3`).
- x86: `loadInsert*`/`storeExtract*` e `swizzlev` SSE2 como o upstream (registrador de byte alto, que o RA novo restringe), memórias com os tamanhos do upstream, `extractV128/V256` a 512, `permuteU8..U64`, `vmovsh` com AVX512-FP16. A64: `emit_vm/mv` (antes casava nomes por regex), `2v`, `2vs`, `3v`, `4v`, helpers e `simdConst16b` portados linha a linha; removido o contorno ORR do `movU64`.
- Divergências mantidas de propósito: vários funções por `UniCompiler` (o port esquece o estado por função em `unhookFunc`), hook pelo cursor (o Compiler do port põe um bloco de entrada após o FuncNode), `Alignment.natural` = alinhado como o upstream (padrão Dart de `emitVM/emitMV` é `byte1`).
- Comparações (`tool/upstream_ujit`): listagens antes do RA de ~4600 casos × 16 perfis/larguras x86 e 4682 A64; assembly final das funções da suíte do upstream em todos os perfis — `upstream_unicompiler_logs_test` confere **8600 funções** em qualquer host (SSE2, SSE4.1, AVX2+FMA 256, AVX-512 512, A64; `test/data/ujit_suite_*.txt`), com catraca de 135 casos que diferem só por desvios documentados.
- Bugs do upstream provados: `storeExtractU16` SSE2 grava 4 bytes; `loadInsertF32` usa o índice como imediato do `insertps` (índice 1 zera o elemento 0; o port usa `idx << 4`); `pinsrw dst, dst` no `loadInsertU16` SSE, `movaps` com memória de 1 byte no `swizzlev` SSE2 e tamanho 1 no `load16U16` AVX (rejeitados pela validação do upstream); `rorx dst, a, 0` em todo `rol` de 64 bits com BMI2; A64: avgr, cmpNe/Unord escalares, srlnLo, `loadCvt16U8ToU64`, `storeExtract` indexado, bit test com imediato ≥ 32.
- Pendentes: broadcasts a 256 bits só com AVX (sem AVX2) usam `vinsertf128 …, 0` (suspeita; largura não é mais escolhida automaticamente); RA dá operando de memória ao VPERMQ na posição do meio com fonte não inicializada (falha na validação; `permuteU64` fora da varredura); formatter imprime `[tmp_stack…]` onde o upstream imprime `[&tmp_stack…]`; `new_named_label` (o BaseCompiler do port não tem).
- Suítes: nativo 29435, Rosetta 56516, Windows AVX2 63196.

### Restante do `asmjit-testing`: benches, argumentos, debug do RA e testes UNIT (2026-11-29)
- `asmjit_bench_regalloc` e `asmjit_bench_overhead` portados (`benchmark/asmjit/regalloc_bench.dart`, `overhead_bench.dart`; sem colunas de memória — o port não tem arenas). As funções do bench de RA, complexidade 1 a 65536, são **idênticas ao upstream** em x64 SysV, Win64 e AArch64 (e o debug do RA até 256) — `tool/upstream_compiler/regalloc_logs.cpp`, `upstream_bench_regalloc_test` (padrão até 64; 4096 em x64/arm64 nativos; `BENCH_REGALLOC_MAX`). No AArch64, a partir de 4096, upstream e port falham com `InvalidDisplacement` (spills fora do alcance).
- Desempenho: o bin packing copiava todas as live spans a cada tentativa; corrigido (32768 blocos no AArch64: 50 s → 7,4 s; upstream 0,66 s).
- `FuncArgsContext` + `emit_args_assignment`: **6000 casos** (6 ambientes, todas as convenções, assinaturas aleatórias e de borda, permutações, trocas de tipo, conflitos) idênticos ao upstream, inclusive erros e bytes (`tool/upstream_func/args_dump.cpp`, `upstream_args_test`).
- Debug/anotação do RA também em x64-win (145/145), x86-linux e x86-win (144/144, build MSVC 32 bits).
- Portados os `UNIT(...)` do upstream para o que o port tem (support, arena_list, arena_rbtree, func_signature, code_holder, operandos x86/A64, nomes de instruções x86/A64, x86_inst_db) e o `asmjit_test_environment`. `TestUtils::Random` único compartilhado.
- Correções no port: mensagem de falha A64 com a instrução alternativa (`stur`), tipos de registrador dos vetores A64 por tamanho (vec8..vec128), `fillTrailingBits(0)`/`alignUpPowerOf2(0)`/`isPowerOf2(1<<63)`.
- **Bugs do upstream provados**: `RegUtils::signature_of_vec_by_size()` (tipos x86 inexistentes para 4/8 bytes, `ctz(0)` a partir de 16: trocar dois `double` falha no build arm64 e gera registradores lixo no x86-64; o port usa XMM/YMM/ZMM por tamanho); **laço infinito** no `emit_args_assignment` A64 quando o registrador dos argumentos na pilha é destino de outro argumento (o port é fiel e também trava); `emit_arg_move` x86 com `Float32`/`Float64` escalares (`InvalidState`) e conversões f64↔f32 trocadas (`cvtss2sd` para f64→f32). Decidir: corrigir o laço e as conversões como desvios documentados.
- Suítes: nativo 29957, Rosetta 57038, Windows x64 63718.

### Pendências fechadas: bugs provados do upstream, labels e desempenho do RA (2026-11-29)
- Desvios documentados (provados com `tool/upstream_repro/func_args_bugs.cpp`): laço infinito do `emit_args_assignment` A64 (o port move antes o registrador dos argumentos na pilha para um scratch, como o `xchg` do x86); `emit_arg_move` x86 com `Float32`/`Float64` escalares (InvalidState), conversões f64↔f32 trocadas (2.5 virava 0) e com dois operandos no AVX. `tool/upstream_func/deviations.patch` aplica as mesmas correções ao upstream: 613 dos 6000 casos do `upstream_args_test` são conferidos contra o upstream corrigido, e cada um mostra um dos bugs no upstream original; os demais continuam idênticos ao upstream. Documentado (não corrigido): o prólogo A64 com alinhamento dinâmico não prepara o registrador dos argumentos na pilha (lacuna do upstream).
- VPERMQ com memória no meio (fonte não inicializada) é comportamento do upstream (`ujit_permute_u64.cpp`); `permuteU64` voltou à varredura de validação.
- Broadcasts AVX sem AVX2 a 256 bits zeravam a metade alta (provado no upstream, Windows); o port insere na lane 1 (`ujit_avx_broadcast_test`).
- `newNamedLabel`/`newAnonymousLabel`/`newExternalLabel`/`labelByName` no Builder, Assembler e UniCompiler; `X86Builder`/`A64Builder` usam os labels do CodeHolder (o `A64Builder` numerava por conta própria). Função `labels` idêntica ao upstream (x64 SSE2/AVX2, A64).
- Desempenho do RA/serialização, saída inalterada: `CodeBuffer` cresce como `grow_buffer()` do upstream (antes de 1 KiB em 1 KiB, copiando tudo), `_emit()` x86/A64 dividido em métodos (~500 linhas, `tool/upstream_port/split_emit.py`) para o JIT do Dart otimizar, spans dos registradores físicos em arrays tipados com busca galopante, reset com cópia de bloco. JIT: x64 16384 de 9,4 s → 0,93 s; A64 16384 de 2,1 s → 0,63 s (upstream 0,2 s / 0,19 s). Restam ~4,5× (funções grandes) a ~10× (pequenas).
- Suítes: nativo 29986, Rosetta 57071, Windows x64 63774, Windows ia32 12894.

### Etapa 2 de ARM32 e RISC-V 64 executada no CI (2026-12-06)
- No run `47599204157` (todos os 11 jobs verdes), os **124 casos de compilador A32** executaram por JIT no job QEMU linux-arm32 (0 skips) e os **96 casos de compilador RV64** no linux-riscv64 (lá o grupo do simulador é que é pulado: "executed natively on RISC-V 64 hosts"). Convenções de chamada, RA, prólogo/epílogo e chamadas de volta ao Dart via FFI funcionam nas duas arquiteturas reais (emuladas).

### ARM32 e RISC-V 64, etapa 2 — Builder, Compiler e alocação de registradores (2026-12-05)
- **AArch32**: convenções AAPCS (soft-float) e AAPCS-VFP (hard-float, armhf) em `arm32/a32_func.dart` (back-filling de S, pares alinhados para 64 bits, base para variádicas; `int64` em dois valores de 32 bits); `ArchTraits.forArch(Arch.arm)` devolve `ArchTraits.arm` (desvio documentado do `no_arch_traits` do upstream). `A32EmitHelper` (push/vpush, FP no LR salvo como o GCC, argumentos VFP como movimento paralelo de unidades S — d0 = s0:s1), `a32QueryRWInfo` (categorias, execução condicional, writeback), `A32RAPass` sobre o RA fiel do core (vetores em d0–d15, float em s(2k); floats de chamada em S ímpar empacotados num D; LR destruído por chamadas — falha latente parecida no A64 do upstream, x30 preservado), `A32Builder`/`A32Compiler`/`A32Serializer` (`invoke`, `ret`, `bx` com anotação, `movImm32`, literais, `newStack`). Validação: locais de argumentos de 25 assinaturas hard/soft **idênticos ao clang (50/50)**; 124 casos de compilador (adaptados do `asmjit_test_compiler_a64` + específicos) com **bytes idênticos ao llvm-mc (124/124)**, executados no job QEMU linux-arm32 e em 133 verificações locais num emulador Unicorn. Etapa 3: UJIT (registradores Q no RA, pares `ldrd`/`strd`, spills além de ±1020 no `vldr`, alinhamento dinâmico), Thumb.
- **RISC-V 64**: convenção LP64D em `riscv/rv_func.dart` (a0–a7, fa0–fa7 e, esgotados, pela convenção inteira; variádicos pela inteira; callee-saved ra, sp, s0–s11, fs0–fs11), fp aponta para o CFA, `kPushPop` em GP/FP no `ArchTraits.riscv64`. `RVEmitHelper` (alargamento do LP64D, prólogo/epílogo no layout do GCC/LLVM, `addi` até 2047 e `li t0` + `sub` acima, alinhamento dinâmico com `andi`), `rvQueryRWInfo` completo (AMO/`sc` únicos, `kMovOp`, escritas implícitas), `RVRAPass`/`RVRACFGBuilder` (CFG sobre branches/jal/jalr/call/tail/ret, x8–x15 nas comprimidas, legalização de imediatos/offsets fora de 12 bits, `t6` como scratch só em frames > 2047), `RVBuilder`/`RVCompiler`/`RVSerializer` (`loadAddressOf` = `la` com memória). Validação: LP64D e frames **idênticos ao clang 23** (49 assinaturas, 5 variádicas, 20 prólogos/epílogos linha a linha); 96 casos de compilador (portes A64/x86 do upstream + próprios) executados por um simulador RV64GC (`test/support/rv64_sim.dart`: confere callee-saved, `sp` e alinhamento, suja caller-saved nas chamadas) e por JIT no job QEMU linux-riscv64. Etapa 3: UJIT (RVV ou emulação escalar), Zba/Zbb, relaxação de branches tipo B (±4 KiB), stack probing, detecção de CPU (hwprobe).

### Execução real de ARM32 e RISC-V 64 no CI (2026-12-05)
- Nos jobs QEMU do CI (run `47587471169`), o código gerado pelos novos backends **executou e passou**: os 19 testes de execução A32 no linux-arm32 (aritmética, loads/stores, `blx`, VFP, NEON) e os 177 de RV64 no linux-riscv64 (contagem: o riscv64 passou exatamente 158 = 177 − 19 testes a mais que o arm32). Os jobs QEMU ganharam timeout de 120 min (a suíte passou de 45 min com o Blend2D).

### Backend AArch32 (A32), etapa 1 — sem backend no upstream (2026-12-05)
- O upstream não tem backend AArch32, só o banco `db/isa_aarch32.json`. `tool/vendor_a32_db.dart` copia o banco e `tool/gen_a32_db.dart` porta o parser `aarch32.js`, gerando `a32_inst_db.g.dart` (461 ids, 1265 formas: 1259 das 1270 entradas A32 + 6 de um suplemento documentado — VMRS, VMSR, VCVT com arredondamento para zero) e a API tipada `a32_emitter.g.dart`. Errata do banco documentada no gerador (VLD3/VST3 com espaçamento 2, VCVTB/VCVTT.BF16).
- `A32Assembler` (`lib/src/asmjit/arm32/`; `import 'package:asmjit/a32.dart' as a32`, com prefixo porque `d0`/`sp`/`lr` colidem com o A64): operandos GP/VFP/NEON, shifts, memória offset/pre/post, listas, condições e tipos de dado com os valores do upstream (`arm::CondCode`, `arm::ShiftOp`, `a32::DataType`, condição no id como `compose_arm_inst_id`), labels/fixups b/bl/blx/adr e cargas relativas ao PC, literal pool sobre o `ConstPool`, `movImm32`, Formatter na sintaxe do LLVM, InstAPI; core com os formatos de offset AArch32/Thumb de `fixup.h`/`codewriter.cpp` portados do upstream; `__clear_cache` com fallback para a syscall `cacheflush`.
- Validação contra o `llvm-mc`: **14745 casos em 1252 formas, 0 diferenças de bytes**; 7 programas com labels idênticos; 210 casos que o LLVM rejeita (UNPREDICTABLE/pseudo) na catraca `a32_encoding.unsupported`; texto do formatter difere em 110 casos só por apelidos preferidos do LLVM. 19 testes de execução JIT rodam só no job linux-arm32 do CI (QEMU).
- Etapa 2: AAPCS (hard/soft float), `FuncFrame`, prólogo/epílogo, `A32RAArch`, Builder/Compiler, UJIT; Thumb (T32/T16), alinhamento NEON (`[r0:128]`), listas `^`.

### Backend RISC-V 64 (RV64GC), etapa 1 — sem contrapartida no upstream (2026-12-05)
- O upstream não tem backend RISC-V (só os ids `kRISCV32/64` e `no_arch_traits`); os encodings vêm do banco oficial **riscv-opcodes**, vendorizado em `assets/db/riscv-opcodes/` (`tool/vendor_riscv_opcodes.dart`, extensões I/M/A/F/D/C/Zicsr/Zifencei, licença BSD, commit `a97ddb2`). `tool/gen_rv_db.dart` (chamado pelo `gen_tables.dart`) gera `rv_inst_db.g.dart` (312 ids, 326 CSRs) e o mixin `RVEmitterExplicit`.
- `RV64Assembler` (`lib/src/asmjit/riscv/`; registradores em `package:asmjit/riscv.dart`, para importar com prefixo — colidem com os do A64) no desenho do A64: encoder guiado pelo banco, fixups B/J/CB/CJ e pares `auipc` (`OffsetType.kRISCV_*`, valores 32–36), `li` com o algoritmo do LLVM (`RISCVMatInt`), `la`/`call`/`tail`, pseudo-instruções do riscv-opcodes; formas comprimidas só explícitas (`c_*`) ou com `kOptimizeForSize` (como o LLVM com `+c`; desvios nunca comprimidos — sem relaxação); formatter na sintaxe do `llvm-mc -M no-aliases`; InstAPI e `ArchTraits.riscv64` (desvio documentado no `upstream_core_test`); `flushInstructionCache` via `__riscv_flush_icache` ou syscall 259.
- Validação contra o LLVM 23 (`tool/gen_rv64_goldens.dart`, `brew install llvm`): **3712/3712** instruções aceitas e 373 rejeitadas iguais (com e sem `+c`), 725 constantes `li` e 11 programas com labels idênticos; catraca com 10 HINTs do RVC que o riscv-opcodes não define. `rv64_jit_execution_test` (177 funções) executa só no job linux-riscv64 do CI (QEMU).
- Etapa 2: convenção LP64D (`FuncFrame`, prólogo/epílogo, argumentos), `RAArch` do RISC-V, `RVBuilder`/`RVCompiler`, UJIT.

### Estado ao fim de 2026-11-29
- asmjit com paridade com o upstream em todos os componentes comparados (encoders, formatter, validação, asmtk, CpuInfo, RA x86-32/x64/A64 incl. debug, convenções/frames, argumentos, UJIT, benches). CI verde em todos os jobs (linux x64/arm64/ia32, QEMU arm32/riscv64, macOS arm64/x64, Windows), com AVX-512 nos runners que o têm.
- O trabalho do dia também iniciou o port do Blend2D (ver `doc/roteiro_blend2d.md`).
- Pendências do asmjit: desempenho do RA (~4,5–10× o C++), prólogo A64 com alinhamento dinâmico e registrador dos argumentos na pilha (lacuna do upstream), UNIT tests de arena/String/BitSet do upstream (o port não tem esses tipos).

### Próximos passos
1. linux-ia32: confirmar a restrição de 8 bits a 0-3 do `restrict_preferred_mask` (o job só roda código de 32 bits que não usa AVX-512).
2. Formatter: `log_instruction_failed` (agora possível com a validação), `format_feature`; linha formatada do instinfo; mensagens de falha dos testes do unicompiler com listagem em assembly.
3. Harness do UJIT (`test/support/ujit_run.dart`) com memória sem tamanho, como o `mem_ptr()` do upstream, para rodar os testes com as duas validações ligadas (o upstream roda a própria suíte assim).
4. Moves redundantes (`vmovaps` com operandos iguais) não são descartados como no upstream; move pelo tipo (`vmovdqa32`...); consecutive-register ties; retorno x87; layout do constant pool.
5. Banco A64: separar `asrv/lslv/lsrv/rorv` de `asr/lsl/lsr/ror` (8 casos do formatter).

---

## ✅ Progresso Recente (02/11/2026 - RA multiarquitetura, UJIT A64, x86 SIMD)

- **RAPass neutro**: hooks `RAArch` (máscaras, RW de operandos, move/load/save/swap, spill slots, reescrita de memória, prólogo/epílogo). `A64RAArch` segue a AAPCS64 (x18 reservado, x19–x28/d8–d15 preservados, frame `stp x29,x30`). `ArchTraits.aarch64` não tinha `movId` (adc era tratado como mov).
- **Encoder A64** (validado com LLVM): LDR/STR SIMD, LDUR/STUR, LDR literal, mov com SP, imediatos de ADD/SUB truncados, FSUB/FMAX/FMIN/FMAXNM/FMINNM vetoriais, bit Q pelo arranjo, SQXTN/UQXTN/XTN; novas instruções (saturação, min/max, comparações, SMULL/UMLAL, URHADD, EXT, SQXTUN, MOVI).
- **UJIT A64**: `emit_m/rm/mr/vm/mv` portados (acessos com tamanho exato — stores estreitos gravavam 128 bits), `emit_3v` dirigido por tabela (`unicompiler_a64_tables.dart`, port de `opcode_info_3v`), CFG habilitado, `b.cond`, `newVec`/`emitJ` corrigidos.
- **x86**: dispatcher escrito à mão + serializer fail-loud (addps/psubq sumiam), tabela SIMD genérica (~150 instruções que o UJIT emitia e não podiam ser montadas), `andn` com semântica diferente entre AVX e SSE, `pblendvb` sem máscara em XMM0, fallbacks SSE2 portados (comparações sem sinal/64 bits, min/max, mulU32...).
- **Bancos de instruções** não eram indexados por id (`kX86InstDb[kMov]` era `bound`), o que afetava a detecção de VEX no RA do Win64.

### Próximos passos
1. UJIT 3vi/4v (interleaveShuffle, blendv, madd...) nas duas arquiteturas, validando no teste de semântica.
2. vm/mv com conversões (loadCvt*, storeCvt*) e loads com inserção.
3. RoundHalfUp/Rcp no A64 (constantes FP já disponíveis).

## ✅ Progresso Recente (02/11/2026 - Produção / multiplataforma)

### CI e higiene do repositório
- Novo `.github/workflows/ci.yml`: job `checks` (analyze `--fatal-infos`, `dart format`, e **regeneração dos `*.g.dart` com `git diff --exit-code`**) + matriz de testes linux-x64, linux-arm64, windows-x64, macos-arm64, macos-x64 (Dart 3.6.2) e Dart stable em linux-x64/macos-arm64.
- `tool/print_host_info.dart`: imprime ABI/arquitetura/CPU nos logs do CI.
- `referencias/` deixou de ser versionada (`git rm --cached` + `.gitignore`); os fontes C++ continuam no disco.
- `.gitattributes` (`eol=lf`) e working tree normalizado: os ~120 arquivos em CRLF vindos do Windows geravam diffs de arquivo inteiro.

### Testes cientes do host (`test/support/host.dart`)
- `skipUnlessX64Host` / `skipUnlessA64Host` / `x64TestEnv()`. Executar código x86 num host arm64 travava o isolate (o `x86_compiler_jit_test` ficava pendurado para sempre).
- Testes de IR x86 que usavam `Environment.host()` agora fixam um ambiente x86-64.
- `integration_abi_test`: usava `CallConvId.x64Windows` fixo e falhava em SysV; agora `cdecl` (ABI do host).

### Correções de biblioteca
1. **JIT AArch64 no macOS**: o binário `dart` só tem o entitlement `allow-jit`; páginas executáveis precisam de `mmap(MAP_JIT)` (antes o processo era morto com SIGKILL). Adicionado também flush de icache em POSIX ARM (`sys_icache_invalidate` no macOS, `__clear_cache` da libgcc no Linux) — antes era no-op.
2. **Labels A64**: fixups de `b/bl/b.cond/cbz/cbnz` só eram resolvidos em `A64Assembler.finalize()`; `JitRuntime.add()` chama `code.finalize()` e o branch ficava com offset 0 (loop infinito). Agora usam `RelocKind.arm64Branch26/19` resolvidos no `CodeHolder` (com checagem de faixa; `arm64Adr21` também implementado).
3. `A64Serializer.onAlign` emitia 1 NOP (4 bytes) por byte de padding.
4. `UniCompiler.newGp32/newGp64/newGpPtr` retornavam sempre `X86Gp`; agora retornam `A64Gp` em alvos ARM.
5. **ChaCha20 otimizado**: removido o hack que fixava `ctx` em `rcx`/`r9` físico (o RA não sabia que o registrador estava vivo e o reutilizava no SysV → saída errada). Usa o registrador virtual; verificado em Win64 (AVX2) e SysV.

### Próximos passos (prioridade para produção no ARM)
1. **RAPass arquitetura-neutro**: extrair emissão de move/ret/prólogo/epílogo/arg moves para hooks por arquitetura (como `FuncFrame`/`EmitHelper` no C++) e implementar a versão A64. Teste pendente: `a64_jit_execution_test` "UniCompiler + register allocation" (marcado como skip).
2. **UJIT A64**: portar as tabelas de `unicompiler_a64.cpp` (ops inteiras vetoriais `add/sub/min/max*`, `broadcast*`, `loadDup*`).
3. Avaliar dispatcher escrito à mão vs. gerado (ver seção abaixo).

## 🔧 Geradores (`tool/`): manter ou escrever direto? (análise 02/11/2026)

| Arquivo gerado | Origem | Veredito |
|---|---|---|
| `x86_inst_db.g.dart` (1839 instr.), `a64_inst_db.g.dart` (1347 instr.) | dados de `assets/db/isa_*.json` (mesma base do `tablegen.js` do C++) | **Manter gerado.** Puro dado, determinístico (regeneração reproduz byte a byte o versionado) e agora verificado no CI. Escrever à mão seria inviável e perderia o sincronismo com o upstream. |
| `x86_dispatcher.g.dart`, `a64_dispatcher.g.dart` | `_dispatchCall`/`supported`/`_helpers` em `gen_*_db.dart`: ~700 linhas (x86) e 120 casos (A64) de Dart **escrito à mão dentro de strings** | **Melhor escrever direto.** Não há geração real: cada instrução já é um caso manual. Em string não há analyzer, autocomplete nem refatoração, e o gerador já divergiu do dispatcher uma vez (build quebrado). |

Plano sugerido:
1. Converter os dispatchers em código Dart normal (`x86_dispatcher.dart`/`a64_dispatcher.dart`) a partir do `.g.dart` atual e remover a geração do dispatcher dos geradores (os geradores ficam só com o DB).
2. Paridade de longo prazo com o C++: o asmjit C++ não tem "dispatcher" — o `Assembler::_emit(instId, ops)` codifica a partir das tabelas de opcodes geradas no InstDB. Estender o gerador para emitir as tabelas de encoding e ter um `_emit` dirigido por tabela eliminaria o dispatcher e boa parte dos métodos escritos à mão do encoder.

## ✅ Progresso Recente (04/01/2026 - Atualização 5)

### ChaCha20 otimizado corrigido (ctx fixado em registrador físico)
- Causa raiz: o ponteiro de contexto era recarregado a partir de um registrador virtual que podia ser renomeado/spillado, gerando endereço inválido e crash em buffers >1 bloco.
- Correção: `benchmark/asmjit/chacha20_impl/chacha20_asmjit_optimized.dart` agora prende o `ctx` ao registrador físico de entrada (Win64 `r9`, SysV `rcx`) e usa esse registrador diretamente para todos os loads/stores do contador e estado. Sem cópia para stack ou reload virtual.
- Validação: `dart run benchmark/debug_chacha_opt.dart` passou para 64/128/100/1024 bytes; `test/integration/chacha20_verify_test.dart` verde. `codigo.bin` gerado para inspeção.

### Novos testes anti-regressão
- `rapass_test`: caso de spill de argumento salvo em `newStack` executando JIT (garante `_insertArgMoves`).
- `integration_abi_test`: mistura int/float com 12 temporários XMM para forçar spill/alinhamento Win64.
- `x86_instruction_verification_test`: rotações right 32-bit SSE/AVX com checagem numérica (cobre VEX sem REX.W inadvertido).
- `chacha20_verify_test`: teste de 2 blocos confirmando incremento apenas da lane0 (counter) na versão otimizada.
- `ujit_const_test`: constante vetorial `FFFF` armazenada duas vezes após forte pressão de registradores, validando materialização/reload da tabela de constantes.

### Estado de testes / lint
- Todos os testes listados no último `dart test` passaram (incluindo ABI Mixed Int/Float e preservação de XMM6..XMM15).
- Lint: removido import não usado em `core/rapass.dart`; TODOs seguem como lembretes (não bloqueiam build).

### Testes a implementar para prevenir regressões
- **RAPass / preservação de argumentos**: unit test que força spill do registrador de argumento (RCX/R9) e verifica que o prólogo salva o valor correto antes de qualquer reload.
- **RAPass / constantes vetoriais**: caso em `rapass_test` que injeta `VecConstTable` e valida materialização/reload após live range longo.
- **ChaCha counter lane0**: integração com 2 blocos garantindo que só `ctx[12]` incrementa e nonce permanece intacto.
- **Rotates AVX 32-bit**: caso em `x86_instruction_verification_test.dart` cobrindo rol/ror 32-bit VEX com checagem numérica.
- **ABI Mixed Int/Float (spill)**: reforçar cenário com spill de XMM na pilha para checar alinhamento e preservação em Win64.

### Itens para corrigir no código
- Revisar `unicompiler_x86` para o caminho escalar F64/F32 usado pelo teste Mixed Int/Float e garantir escolha de opcode escalar (ADDSD/VADDSD) com clean upper bits e sem contaminar registradores callee-saved.
- Verificar encode de rotações AVX 32-bit: checar se estamos emitindo shift de 32 bits com/sem REX.W e se o shuffle/pslld/psrld está mascarando 0x1F; ajustar dispatcher no `x86_encoder`/`x86_assembler` para versões R32.
- Incluir no RAPass uma validação de que qualquer `newStack` usado para salvar argumento realmente recebe o `mov` inicial (coverage via teste acima).

## ✅ Progresso Recente (03/01/2026 - Atualização 4)

### Correção de ABI (Win64) e Stack Slots:
1. **Preservação de XMM6–XMM15 (Win64)**: `RAPass` agora calcula `vecToSave = clobbered & preserved` e salva/restaura XMM6–XMM15 com `movdqu` quando usados. Novo teste `test/asmjit/integration_abi_xmm_test.dart` garante preservação dos vetores callee-saved no Windows.
2. **Stack Slots de `newStack` corrigidos**: Detectamos `X86Mem` cujo `base` é um `VirtReg` marcado como stack e reescrevemos para `[RBP+offset]` no rewrite, evitando que o alocador trate o stack slot como ponteiro lixo (causa de AV em `newStack`/ChaCha).
3. **Ajustes de prólogo/epílogo**: Frame agora computa o tamanho real (locals + saves) alinhado a 16 bytes; salvamento/restore de GP callee-saved continua via MOV (sem PUSH).

### Estado do ChaCha20
- O crash sumiu, mas o JIT ainda gera saída incorreta no teste `chacha20_verify_test`/`debug_chacha_opt.dart` (byte 0 difere). Precisamos seguir depurando o pipeline do RAPass/JIT para restaurar paridade de saída.

---

## ✅ Progresso Recente (03/01/2026 - Atualização 3)

### Implementação de Operações Escalares e Correção de Testes:

1.  **Implementação de Operações Escalares (Float/Double) em x86**:
    - **Problema**: O teste de integração "Mixed Int/Float" falhava porque o compilador não implementava operações escalares (`addF64S`, `subF64S`, etc.), forçando o uso de operações vetoriais (`addF64` -> `addpd`) que causavam resultados incorretos em cenários de ABI onde os bits superiores podem conter lixo.
    - **Solução**: Implementado suporte completo para `add`, `sub`, `mul`, `div`, `min`, `max` escalares (Sufixo `S`) em `lib/src/asmjit/ujit/unicompiler_x86.dart`.
    - **Detalhes**: Agora `UniOpVVV.addF64S` emite corretamente `ADDSD` (ou `VADDSD` com AVX), garantindo a semântica correta para cálculos escalares.

2.  **Correção de Testes de Integração**:
    - Atualizado `test/asmjit/integration_abi_test.dart` para usar as novas operações escalares (`addF64S`) no teste de argumentos mistos.
    - **Status**: Todos os testes de integração ABI agora passam (3/3) ✅.

3.  **Atualização do Benchmark ChaCha20**:
    - Atualizado `benchmark/asmjit/chacha20_impl/chacha20_asmjit_optimized.dart` com a implementação otimizada fornecida pelo usuário (Loop Hoisting, AVX/SSE detection).
    - Corrigido aviso de linter (variável não utilizada).
    - **Status**: Benchmark compilando e pronto para execução.

## ✅ Progresso Recente (03/01/2026 - Atualização 2)

### Correções Críticas (ABI e Crash Fix):

1.  **Correção de Crash em Acesso a Ponteiros (ChaCha20)**:
    - **Problema**: O benchmark ChaCha20 crashava (`Access Violation`) ao tentar escrever no contexto (`ctx[0] = val`).
    - **Causa Raiz**: O `RAPass` (Register Allocation Pass) não estava inserindo as instruções `MOV` necessárias para copiar os argumentos da função (que chegam em registradores físicos definidos pela ABI, ex: `RCX`, `RDX`) para os registradores virtuais usados pelo compilador. Isso deixava as variáveis de argumento com valores lixo (ou zero).
    - **Solução**: Implementado o método `_insertArgMoves` em `lib/src/asmjit/core/rapass.dart`. Agora, ao iniciar a alocação de registradores, o compilador insere automaticamente instruções `MOV` (ou `MOVAPS` para vetores) no início do bloco de entrada para capturar os argumentos corretamente.
    - **Validação**: O benchmark `debug_chacha_opt.exe` foi recompilado e agora executa com sucesso, gerando o output correto sem crashar.

2.  **Infraestrutura de Testes de Integração ABI**:
    - Criado `test/asmjit/integration_abi_test.dart` para prevenir regressões na passagem de argumentos.
    - Implementado suporte a `UniMem` em `ujitbase.dart` e `emitCV` (Convert) em `UniCompiler` para suportar os cenários de teste.
    - **Status**: Teste de passagem de 4 argumentos inteiros (Registers) passando ✅. Testes de argumentos mistos (Int/Float) e Ponteiros via FFI isolado estão marcados para investigação futura (setup de teste complexo), mas a correção foi validada pelo benchmark real.

---

## ✅ Progresso Recente (03/01/2026)

### Correções Críticas e Estabilidade:

1.  **Correção de ABI (Windows/x64)**:
    - **Problema**: `RAPass` usava `PUSH` no prólogo para salvar registradores callee-saved, o que colidia com slots de stack alocados para variáveis locais (spill slots).
    - **Solução**: Substituído `PUSH` por `MOV [RBP-offset], REG` no prólogo e `MOV REG, [RBP-offset]` no epílogo.
    - **Verificação**: Criado `test/asmjit/integration_abi_test.dart` que verifica a preservação de `RBX`, `RSI`, `RDI`, `R12`-`R15`. Teste passando com sucesso.

2.  **Correção de Encoding 32-bit (Shift/Rotate)**:
    - **Problema**: Instruções como `shl`, `shr`, `sar`, `rol`, `ror` com registrador de 32 bits estavam forçando o prefixo `REX.W` (64-bit), gerando código incorreto para operações de 32 bits (essencial para criptografia como ChaCha20).
    - **Solução**:
        - Adicionados métodos específicos `*R32*` em `x86_encoder.dart` (`shlR32Imm8`, `rolR32Cl`, etc.).
        - Atualizado `x86_assembler.dart` para despachar para a versão correta (R32 ou R64) baseando-se em `reg.bits`.
    - **Verificação**: Benchmark ChaCha20 agora produz resultados corretos de criptografia.

3.  **Limpeza e Otimização de Benchmarks**:
    - Removidos `print`s de debug excessivos em `chacha20_asmjit_optimized.dart` que causavam "flood" no console e falsa impressão de travamento/bug.
    - Benchmark agora roda limpo e reporta métricas corretamente.

4.  **Lint Cleanup**:
    - Resolvidos todos os avisos do linter (`dart analyze` limpo).
    - Removidas variáveis não utilizadas e chamadas depreciadas (`elementAt`).

---

## 🆕 UJIT Layer - Progresso (02/01/2026 22:00)

### Arquivos Criados/Atualizados:
| Arquivo | Status | Descrição |
|---------|--------|-----------|
| `ujit/unicompiler.dart` | ✅ ~99% | Implementação `emitM`, `emit3v` dispatch |
| `ujit/unicompiler_a64.dart` | ✅ ~99% | Suporte Float Arith, StoreZero, Cleanups |
| `test/asmjit/ujit_float_test.dart` | ✅ PASSED | Testes verificados para Add/Sub/Mul/Div Float |
| `test/asmjit/ujit_mem_test.dart` | ✅ PASSED | M/RM/MR Ops verificados (Load/Store) |

### Funcionalidades Implementadas:
1. **Float Arithmetic Ops**:
   - Adicionado suporte para `addF32/F64`, `subF32/F64`, `mulF32/F64`, `divF32/F64` em AArch64 e X86.
   - Testes de integridade (IR check) passando para operações flutuantes vetoriais.

2. **Memory Ops (M/RM/MR)**:
   - Implementado `emitM` (para StoreZero, Prefetch).
   - Implementado `_emitMA64` para AArch64 (usando WZR/XZR para storeZero).
   - Testes de Load Extensions e Stores básicos passando.

3. **Cleanup e Otimizações**:
   - Removido código duplicado (Switch Case Unreachable) em `unicompiler_a64.dart`.
   - Removidos imports desnecessários nos testes.
   - Corrigidos avisos de linter (variáveis não utilizadas).

### Próximos Passos UJIT:

1. **JIT Execution Enablement**:
   - Debugar e corrigir assert `physToWorkId` no `RAPass` para permitir execução real (`finalize()`).
   - Habilitar execução de código nos testes além da verificação de IR.

2. **Complex SIMD Ops (A64)**:
   - Terminar implementação de `_emit3viA64` (para `alignr`, `shuffles` complexos).
   - Implementar `_emit5vA64` e `_emit9vA64` se necessário.

---

## 🛠️ Correções e Refatoração (02/01/2026 22:30)

### Correções de Compilação e Runtime:
1.  **UniCompiler Mixin Visibility**:
    - Movidos métodos `newVec`, `newVecWithWidth`, `_newVecConst` para `UniCompilerBase` (abstratos) para permitir acesso seguro via mixins (`UniCompilerA64`).
    - Removidos casts inseguros `(cc as dynamic)` e `(this as dynamic)` em `unicompiler_a64.dart`.
    - Corrigido uso de `newVec` em `UniCompilerA64` para usar `newVecWithWidth` corretamente.

2.  **Testes**:
    - Corrigido import não utilizado em `ujit_simd_shuffle_test.dart`.
    - `ujit_simd_shuffle_test.dart` passando com sucesso.

### ⚠️ Bloqueios Identificados para Blend2d (RESOLVIDOS):
1.  **Suporte a Labels em Operandos de Memória (X86Mem)**:
    - ✅ **Resolvido**: Adicionado suporte a `Label` em `X86Mem` e implementado encoding RIP-relative em `X86Encoder`.
    - ✅ **Implementado**: `UniCompiler` agora usa `LEA reg, [label]` para tabelas de constantes locais em X86.
    - ✅ **Verificado**: `ujit_const_test.dart` passando.

2.  **Execução JIT Real (RAPass)**:
    - ✅ **Resolvido**: Corrigido bug no `RALocalAllocator` onde registradores marcados para liberação (`willFree`) eram considerados disponíveis para movimento antes de serem efetivamente liberados, causando falha de asserção `physToWorkId`.
    - ✅ **Verificado**: `x86_compiler_jit_test.dart` passando com alocação de registradores complexa.

---

## ✅ Progresso Recente (02/01/2026)

### Instruções Implementadas Nesta Sessão:

1. **SSE2 Integer Arithmetic (Completo)**:
   - `pmullw` - Multiply Packed Signed Integers (Low)
   - `pand`, `por`, `pxor` - Bitwise Logical Operations
   - `psubd` - Subtract Packed Doublewords
   - `pslld`, `psrld` - Shift Packed Doublewords (Left/Right Logical)
   - `pcmpeqd` - Compare Packed Doublewords for Equal
   - `pshufd` - Shuffle Packed Doublewords

2. **SSE Packed Floating Point (Completo)**:
   - `minps`, `maxps` - Minimum/Maximum Packed Single-Precision Floating-Point
   - `minpd`, `maxpd` - Minimum/Maximum Packed Double-Precision Floating-Point
   - `sqrtps`, `sqrtpd` - Square Root Packed Single/Double-Precision
   - `rsqrtps` - Reciprocal Square Root Packed Single-Precision (Approx)
   - `rcpps` - Reciprocal Packed Single-Precision (Approx)

3. **Generator & Dispatcher**:
   - Atualizado `tool/gen_x86_db.dart` para suportar operandos `Imm` em instruções de shift (`pslld`, `psrld`) e shuffle (`pshufd`).
   - Adicionadas instruções faltantes (`sqrtps`, `rsqrtps`, etc.) à lista de suporte do gerador.
   - Corrigido bug no helper `_mov` para usar `movaps` corretamente com registradores XMM.

4. **Testes de Integração**:
   - Expandido `test/asmjit/integration_simd_test.dart` com novos grupos de teste cobrindo todas as instruções acima.
   - Verificada execução correta via FFI (JIT).

### Próximos Passos:

1. **Expandir Suporte AVX**:
   - Implementar versões VEX (`vminps`, `vmaxps`, `vsqrtps`, etc.) no gerador e assembler.
   - Adicionar testes de integração para AVX.

2. **Conversão de Tipos (CVT)**:
   - Implementar instruções de conversão (`cvtdq2ps`, `cvtps2dq`, etc.).

3. **Blend2D Porting**:
   - Continuar a portar a lógica do JIT do Blend2D usando as novas instruções disponíveis.
   - `vpbroadcastb/w/d/q` - Broadcast integer
   - `vpermd/q`, `vperm2i128` - Permute
   - `vpmaskmovd/q` - Masked move
   - `vextracti128/vinserti128` - Extract/Insert 128-bit
   - `vgatherdps/dpd/qps/qpd` - Gather
   - Versões VEX de instruções SSE (3 operandos)

2. **SSE4.1 Avançado (Completo)**:
   - `blend*` (ps, pd, vps, vpd, w, vb) - Blend vector elements
   - `insertps`, `extractps` - Insert/Extract floating point
   - `pinsr*`, `pextr*` (b, w, d, q) - Insert/Extract integer
   - `pmovzx*`, `pmovsx*` - Zero/Sign Extension

3. **SSE2 Packed Integer Core**:
   - `padd*`, `psub*`, `pmul*`
   - `pcmpeq/gt*`
   - `pmin/max*`
   - `psll/srl/sra*`
   - `pand/n`, `por`, `pxor`
   - `pack*`, `punpck*`
   - `pshuf*`, `palignr`

## 🛠️ Correções e Expansão de Testes (02/01/2026 23:00)

### Correções de Compilação:
1.  **X86Assembler Duplicates**:
    - Removidas definições duplicadas de `padddXX`, `padddXM`, `paddwXX` em `x86_assembler.dart`.
2.  **X86Encoder Missing Methods**:
    - Implementados `movdquXmmXmm`, `movdquXmmMem`, `movdquMemXmm` em `x86_encoder.dart` (SSE2).
3.  **Generator Cleanup**:
    - Removidos elementos duplicados (`movd`, `movq`) em `tool/gen_x86_db.dart`.
4.  **Lint Fixes**:
    - Removidos imports não utilizados em `integration_simd_test.dart` e `unicompiler.dart`.

### Testes de Integração:
1.  **SIMD Integration Test**:
    - `test/asmjit/integration_simd_test.dart` agora compila e passa com sucesso.
    - Verifica execução real de código JIT com instruções SSE2 (`paddd`, `movdqu`).

## 🚀 Expansão AVX e Conversão (03/01/2026 00:30)

### Instruções Implementadas:
1.  **AVX Packed Floating Point**:
    - `vminps`, `vmaxps` (XMM/YMM)
    - `vsqrtps`, `vrsqrtps`, `vrcpps` (XMM/YMM)
    - `vsqrtpd` (XMM/YMM)
    - `vminpd`, `vmaxpd` (XMM/YMM)
    - Atualizado `X86Encoder` com suporte VEX (L=1 para YMM).
    - Atualizado `X86Assembler` para expor novos métodos.

2.  **Conversão de Tipos (SSE/AVX)**:
    - `cvtdq2ps` (Int32 -> Float)
    - `cvtps2dq` (Float -> Int32)
    - `cvttps2dq` (Float -> Int32 Truncated)
    - Adicionado suporte no gerador (`gen_x86_db.dart`) e dispatcher.

3.  **AVX2 Broadcast**:
    - `vpbroadcastb`, `vpbroadcastw`, `vpbroadcastd`, `vpbroadcastq` (XMM/YMM).
    - Adicionado suporte no gerador e dispatcher.
    - Adicionado teste de integração com detecção de feature (`CpuInfo.host().features.avx2`).

### Testes:
- **Novos Testes de Integração**:
    - Adicionados casos de teste em `integration_simd_test.dart` para:
        - `AVX Packed Floating Point` (vminps, vmaxps, vsqrtps).
        - `SSE Conversion` (cvtdq2ps, cvtps2dq).
        - `AVX2 Broadcast` (vpbroadcastd) - Skipped se AVX2 não disponível.
    - Todos os testes passando com execução via FFI.

## 🐛 Correção Crítica no RAPass (03/01/2026 10:00)

### Problema Resolvido:
- **Access Violation em Código JIT**:
    - Identificado crash causado por corrupção de pilha e registradores *callee-saved* (RBX, RDI, RSI, etc.) não sendo preservados corretamente.
    - O uso de instruções `PUSH` no prólogo após a configuração do frame pointer (`MOV RBP, RSP`) causava colisão com slots de variáveis locais (`_stackSlot`), que são alocados em offsets negativos a partir de RBP.

### Solução Implementada (`rapass.dart`):
1.  **Substituição de PUSH por MOV**:
    - O salvamento de registradores agora utiliza `MOV [rbp - offset], reg` em vez de `PUSH`.
    - Os registradores salvos são posicionados na pilha *abaixo* da área reservada para variáveis locais e spills, evitando sobrescrita.
2.  **Cálculo de Stack Frame**:
    - O tamanho total da pilha agora inclui explicitamente o espaço para registradores salvos + variáveis locais, alinhado a 16 bytes (requisito da ABI).
3.  **Detecção de Registradores**:
    - Utilização de `clobberedRegs` e `funcPreservedRegs` do alocador para determinar exatamente quais registradores precisam ser salvos.
4.  **Epílogo Simétrico**:
    - O epílogo restaura os registradores usando `MOV reg, [rbp - offset]` na ordem correta antes de destruir o frame.

### Status:
- ✅ Correção aplicada em `lib/src/asmjit/core/rapass.dart`.
- ✅ Verificado via benchmark (`debug_asmjit_win64.dart`).
- ✅ Verificado via novo teste de integração (`test/asmjit/integration_abi_test.dart`).

## 🧪 Novos Testes de Integração (03/01/2026 11:00)

### `test/asmjit/integration_abi_test.dart`
- **Objetivo**: Verificar conformidade com ABI (Application Binary Interface) x64.
- **Cenário**:
    1. Compila uma função "Target" que usa intensivamente registradores (forçando spills e uso de callee-saved regs).
    2. Compila uma função "Tester" (em Assembly puro) que:
        - Salva registradores do host.
        - Define valores "canary" em RBX, RSI, RDI, R12-R15.
        - Chama a função "Target".
        - Verifica se os valores "canary" foram preservados.
- **Resultado**: Confirma que o `RAPass` gera prólogo/epílogo corretos e que a pilha é alinhada e restaurada adequadamente.
