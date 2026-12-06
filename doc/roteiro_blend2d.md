# Roteiro Portação Blend2D: C++ → Dart

**Referência**: `C:\MyDartProjects\asmjit\referencias\blend2d-master`  
**Target**: `C:\MyDartProjects\asmjit\lib\src\blend2d`  
**Objetivo**: Biblioteca gráficos 2D alta performance multiplataforma (Windows, Linux, macOS, Android, iOS)

mantenha este roteiro atualizado

**Estratégia**: Duas implementações:  
1. **JIT-acelerada** usando AsmJit (`lib/src/asmjit`)  
2. **Reference/Pure Dart** sem dependências (portátil)

**IMPORTANTE**: Manter `blend2d/`, `asmjit/`, `asmtk/` completamente separados (futuros pacotes independentes).

FOCO em PERFORMACE micro otimização é importante otimizar o maximo possivel
---

## 🔄 Recomeço do port (2026-11-29)

O port anterior (`pipeline_reference.dart`, `pipeline_compiler.dart`...) foi removido (`lib/src/blend2d` estava vazio); as seções "Status de Testes / Crash" e "Status Atual" abaixo descrevem esse port antigo e ficam só como histórico.

Novo método, o mesmo usado no asmjit (ver `doc/roteiro_novo.md`): **port fiel, linha a linha**, nomes do upstream, e validação contra o Blend2D C++ compilado (cmake, estático, Release) — programas C++ em `tool/upstream_blend2d*/` gravam os resultados do upstream em `test/data/blend2d_*.txt`, e os testes em `test/blend2d/` exigem igualdade exata. O JIT do pipeline usará o UJIT do port do asmjit (já fiel ao upstream).

- Esqueleto: `lib/blend2d.dart` + `lib/src/blend2d/core/result.dart` (`BLResultCode`, 85 códigos do `api.h`).
- Primeira leva (em andamento, subagentes em paralelo, cada um dono de uma pasta):
  1. **Núcleo**: `support/`, tipos e enums do `api.h`, modelo de objetos, `BLArray`, `BLString`, `BLVar`, `BLBitArray`/`BLBitSet`, `BLRgba*`, `BLFormat`/`BLFormatInfo`, `BLImage`, `BLPixelConverter`, `compopinfo`, `BLRuntime`; script `tool/upstream_blend2d/build.sh` para todos.
  2. **Geometria**: `geometry/` (bezier, tolerance, sizetable), tipos de `geometry.h`, `BLMatrix2D`, `BLPath`, stroker (`pathstroke`).
  3. **Compressão e Unicode**: adler32/crc32, deflate (decoder e encoder byte a byte igual ao upstream), `unicode/`.
- **Compressão e Unicode — concluído (2026-11-29)**: `lib/src/blend2d/compression/` (checksum, deflatedefs, deflatedecoder + fast + utils, deflateencoder, matchfinder) e `lib/src/blend2d/unicode/unicode.dart` portados linha a linha. Encoder **byte a byte idêntico** ao upstream nos níveis 0–12 (1755 streams); decoder reproduz código de retorno, tamanho e hash em 1934 casos (íntegros, em pedaços, truncados, corrompidos, lixo); 336 checksums e 1890 validações/conversões Unicode (`tool/upstream_blend2d_compression/compression_dump.cpp` → `test/data/blend2d_compression_*.txt`, `blend2d_unicode.txt`). Portados `checksum_test`, `deflate_test` (completo com `BLEND2D_FULL_TESTS=1`) e `unicode_test`; verificação cruzada com o zlib do `dart:io`. Bugs do upstream provados (`compression_dump proof`) e corrigidos como desvios: leitura fora da tabela de offsets no loop rápido (símbolos 30/31), loop infinito em `decode()` após o fim do stream, `compress()` com APPEND truncando o array. AOT no M4: decoder 50–75% do upstream (880–1230 MB/s em texto), encoder 30–100% (níveis 1–6 são o ponto fraco), CRC32 (slicing-by-8) 3,5× o build sem extensões, ADLER32 ~1/5. Cópias privadas a unificar com o núcleo: `ByteArray`/`BLModifyOp`, `BLTextEncoding`, `BLRandom` (teste).
- **Geometria, matriz, path e stroker — concluído (2026-11-29)**: `core/geometry.dart` (tipos do `geometry.h`), `geometry/` (bezier, commons, tolerance, sizetable; `geometry/math.dart` com o subconjunto de `support/math` até existir `support/`), `BLMatrix2D` (`core/matrix.dart`), `BLPath` (`core/path.dart`: construção, arcos, `add_geometry` de todos os tipos, faixas, reverse, transform, `fit_to`, info/caixas, figure range, closest vertex, hit test, PathIterator/PathAppender, BLApproximationOptions, BLStrokeOptions) e o stroker (`core/pathstroke.dart`: caps, joins miter/bevel/round, offset de quads, aproximação cúbica→quad, cusps; o upstream não implementa dash). **Bit a bit iguais ao upstream**: 1450 casos de matriz, 3930 de bezier, 600 scripts de path (+ crescimento de capacidade até 1M) e 1400 strokes (`tool/upstream_blend2d_geometry/`, build com `-ffp-contract=off` — o clang funde multiplica-soma em FMA no arm64; as chamadas de libm do upstream são gravadas e reproduzidas nos testes, que passam com dados de arm64 e de x86_64 SSE2). Bugs do upstream provados e corrigidos: polígonos/arrays CCW lendo além do array, `add_geometry(PATH, self, CCW)` invertendo vértices não inicializados, `fit_to` com curva inicial lendo antes do array. Stroke ~2,2× o C++ (AOT). Pendências: `BLModifyOp`/`BLRange` em `path.dart` até portar `api.h` (unificar com `compression/bytearray.dart`).
- **Núcleo e support — concluído (2026-11-29)**: modelo de objetos fiel (`BLObjectDetail` de 16 bytes em `Uint32List` + impl com contagem de referências e copy-on-write; `.from()` compartilha, `reset()` libera — sem destrutores em Dart, temporários devem ser liberados à mão), enums do `api.h` (`core/api.dart`: `BLModifyOp`, `BLRange`, `blSizeMax`), `BLRgba*` exatos em float32, `BLRuntime` (CPU via `CpuInfo` do asmjit), `BLRandom`, `BLArray`, `BLString` (SSO de 14 bytes), `BLVar`, `BLBitArray`, `BLBitSet` (com builder), `BLFormatInfo`, `BLPixelConverter` (todos os conversores escalares), `BLImage` (create/convert/scale, dados externos), tabelas de compop/simplificação (`core/compop*.dart`), `tables/tables.dart` e `support/` (IntOps, Math — absorveu `geometry/math.dart` —, BitOps, algorithm, MemOps, HashOps, LookupTable, FixedBitArray). Definições únicas: geometria/compressão/unicode atualizados (`ByteArray` agora adapta `BLArray<uint8_t>`). Validação (`tool/upstream_blend2d/build.sh <dir> [arm64|x86_64]` com `-ffp-contract=off` + `tool/gen_blend2d_data.dart`): containers 3885/3885, bits 3365/3365, pixels 3487/3619 (132 casos com UB do upstream ignorados), compop 1920/1920, support 3849 linhas (exato salvo valores de libm, por ulps); testes unitários do upstream portados. Bugs do upstream provados e corrigidos: assign de string curta em string compartilhada, `assign_data`/`replace_data`/truncate de arrays, `assign_words` do BitSet (trava), `reserve` de BitArray compartilhado, pixel converter multi-step, escala A8 estreita. O upstream x86_64 difere do arm64 em 225 pares de formatos (conversores SIMD); o port segue o caminho genérico (arm64). Pendentes: alocadores de arena (coleções Dart), filesystem, leitura/escrita de imagens (codecs), conversores SIMD/JIT; `FormatExt` e máscaras de `Pipeline::Signature` devem ir para `pipeline/pipedefs.dart`.
- **Rasterizador analítico — concluído (2026-11-29)**: `lib/src/blend2d/raster/` porta linha a linha `edgestorage_p.h` (com `EdgeArena`, semântica do `ArenaAllocator` com layout de 64 bits, para dividir os vetores de arestas nos mesmos pontos do upstream), `edgebuilder_p.h` (fontes poly/polyI/path/reverso do stroker, transformações scale/affine, recorte analítico de linhas, achatamento e recorte de quad/cúbica/cônica, bordas acumuladas), `analyticrasterizer_p.h` (todas as OPTIONS, banding), `CommandProcSync::fill_analytic` (+ subconjunto de `WorkData`), as operações de arestas de `rastercontextops` (polígonos, paths, stroke via `stroke_geometry_sink`) e a parte de cobertura do `FillAnalytic_Base::fill_func` de referência (`AnalyticMaskFill`, a mover para `pipeline/`). **Bit a bit igual ao upstream** (`tool/upstream_blend2d_raster/raster_dump.cpp`, que roda os próprios templates do upstream → `test/data/blend2d_raster_{fill,lines,misc}.txt`): 662 casos de preenchimento (arestas, células/bits de cada banda, sobras no zero buffer e máscara final de 8 bits; non-zero e even-odd; strokes com replay da libm) e 3000 linhas; dados idênticos entre os builds arm64 e x86_64 do upstream; portado `analyticrasterizer_test.cpp`. Coordenadas NaN/infinitas ficam de fora (no upstream o `trunc_to_int` é UB: o build x86 trava, o arm64 dá 0). Desempenho AOT no M4: preenchimento 1,3–2,1× mais lento que o upstream sem JIT (`tool/bench_blend2d_raster.dart` × `raster_bench.cpp`). Cópias a unificar: `EdgeArena`, `WorkData`, `AnalyticMaskFill`, `A8Info`/`FillRuleMask`/`FillDataAnalytic` (de `pipedefs`).
- **Codecs — concluído (2026-11-29)**: `core/imagecodec`, `imagedecoder` e `imageencoder` (registro de codecs, busca por nome/extensão/dados), `core/filesystem` (`read_file`/`write_file`) e `BLImage` `read/write_from/to_file/data`. `codec/` com BMP, QOI, PNG/APNG (+ `pngops`, só o filtro de referência) e o decoder JPEG (IDCT e conversão de cor de referência). Encoders BMP/PNG/QOI **byte a byte idênticos** ao upstream (555 codificações, PNG nos níveis 0–12); decoders reproduzem resultado, info e hash dos pixels em 1036 casos BMP/PNG/QOI e 2204 JPEG (38 fixtures, truncados e corrompidos) — `tool/upstream_blend2d/codec_dump.cpp`, `codec_jpeg_dump.cpp` → `test/data/blend2d_codec*.txt`. Portados `imagecodec_test`, `codec_test` (sem `BLContext`) e `pngopssimdimpl_test`. Bugs do upstream provados e corrigidos: escrita fora da imagem no RLE do BMP (ASAN), leitura além dos dados em PNG de 33 a 40 bytes, leitura além da entrada após restart marker no JPEG (ASAN). AOT no M4: JPEG 34–58% do upstream, PNG ~38%, QOI ~40%, BMP ~6% (limitado pelo conversor de pixels genérico). Pendências: corpus PNG/BMP feito à mão (entrelaçado de 1/2/4 bits, paleta, OS/2, bitfields; suspeita no `deinterlace_bits<2>`), `BLFile`/mmap, desempenho, helpers de `pixelops/scalar_p.h` copiados em `qoicodec.dart`.
- **Pipeline de referência, gradientes e patterns — concluído (2026-11-29)**: `pipeline/pipedefs.dart` (Signature, FillType/FetchType, DispatchData, FillData box/BoxU/mask/analytic, FetchData, `FetchUtils` `init_pattern_*`/`init_gradient`; definição única de `A8Info`/`FillRuleMask`/`FillData` usada pelo `raster/`, e as máscaras de Signature saíram de `compopinfo.dart`), `pipeline/piperuntime.dart`, `pipeline/reference/` (fills BoxA/Mask/Analytic — `AnalyticMaskFill` agora é o próprio `fillAnalytic` com compositor que grava a máscara —, fetchers sólido/pattern alinhado/fx-fy/affine NN+bilinear/gradientes linear-radial-cônico NN+dither, comp ops SrcCopy/SrcOver/Plus — os únicos do pipeline de referência —, PipeStaticRuntime), `pixelops/` (scalar, funcs, interpolação genérica de LUT), `core/gradient.dart` (+ `gradient_test`) e `core/pattern.dart`. **Bit a bit iguais ao upstream** (`tool/upstream_blend2d/gradient_dump.cpp`, `pipeline_dump.cpp`; arm64 = x86_64): 250 LUTs, 300 infos, 220 scripts de API, 650 fetch datas e 3000 preenchimentos aleatórios (PRGB32/XRGB32/A8, SrcOver/SrcCopy, BoxA/BoxU/analítico, sólido, patterns com 9 extend modes, gradientes). Bugs do upstream provados e corrigidos: `assign_stops` perdendo o último stop de arrays não ordenados, `remove_stops_by_index` esvaziando gradiente compartilhado, `reserve` com heap overflow; UB do upstream (`init_pattern_affine` com altura 0, SIGFPE) fora dos dados. AOT: 13–62% da velocidade do pipeline de referência C++ (radial é o pior, sólido copy vira memset vetorizado no C++). Pendentes: otimizar hot loops (fetch em span, radial/cônico sem `Float32List`), dumps com listas de máscara arbitrárias e cônico nos fills, interpolação SSE2/AVX2 (não exata; o port segue a genérica), integração com `BLContext`.
- **Fontes e OpenType — concluído (2026-11-29)**: `core/font*.dart` (BLFont, BLFontFace, BLFontData, feature/variation settings bit a bit iguais no SSO, tag data/tag sets), `glyphbuffer`/`glyphrun`, `support/scopedbuffer` e `opentype/` (core, name, cmap 0/4/6/10/12/13, metrics, platform, kern legado, glyf escalar com compostos, CFF/CFF2 com CID e interpretador Type2, layout GDEF/GSUB/GPOS) portados linha a linha; API exportada em `lib/blend2d.dart`. `tool/upstream_blend2d/font_dump.cpp` → `test/data/blend2d_font.txt`: 14 fontes (ABeeZee commitada, OFL; 13 fontes de sistema do macOS lidas no teste e puladas quando ausentes) — face info, nomes, métricas, cmap (~12k code points), cobertura, advances/bounds, contornos, shaping de 10 textos × 7 conjuntos de features, text metrics e glyph-run outlines — **100% iguais ao upstream**, nativo e Rosetta x64. O glyf ASIMD do upstream (arm64) difere do escalar/x86 em contornos degenerados; o port segue o escalar. Bug do upstream provado e corrigido: `bl_glyph_buffer_set_glyphs()` lia `uint32` com avanço de 2 bytes. Quirks do upstream mantidos e comentados (TagSet, kern, CFF `ifelse/index/roll`, validação de lookups do layout). Pendentes: `BLFontManager`, testes unitários de feature/variation settings/tag data/font, glyf SIMD.

- **Fontes e codecs — sobras concluídas (2026-12-05)**: `BLFontManager` + `support/arenahashmap` portados linha a linha (a ordem de buckets do `ArenaHashMap` decide o empate entre famílias que só diferem em caixa). `fontmanager_dump.cpp` → `blend2d_fontmanager.txt` (API, 75 variantes do ABeeZee com família/peso/largura/estilo alterados, 76 faces de 21 fontes do macOS, puladas se ausentes) **100% igual ao upstream** (arm64 = x86_64). Portados `fontfeaturesettings_test`, `fontvariationsettings_test`, `fonttagdataids_test`, `fonttagdatainfo_test` e `font_test`. Corpus PNG/BMP feito à mão (`test/blend2d/codec_corpus.dart`, 580 arquivos gerados no teste por `tool/gen_codec_corpus.dart`; `codec_corpus_dump.cpp` → `blend2d_codec_corpus.txt`): PNG tipos 0/2/3/4/6 de 1–8 bits com e sem Adam7, tRNS, paletas, IDAT múltiplos, CgBI, APNG; BMP OS/2 e V1–V5, bitfields, top-down, malformados — iguais ao upstream, e os 146 pares entrelaçado/não entrelaçado decodificam igual no port. **Bugs do upstream provados e corrigidos**: finais de linha de `deinterlace_bits<2|4>` (17 imagens entrelaçadas decodificavam diferente; o ImageMagick concorda com o port; patch em `tool/upstream_blend2d/patches/pngcodec_deinterlace_bits.diff`, 18 linhas conferidas contra o upstream corrigido) e APNG com `DISPOSE_OP_PREVIOUS` no primeiro frame (memória não inicializada; tratado como BACKGROUND, como a especificação). PNG indexado sem PLTE: paleta zerada (o upstream lê lixo). Helpers do QOI unificados com `PixelOpsScalar`. Pendentes: `BLFile`/mmap (não usado), blend APNG "over" (TODO no upstream), PNG de 16 bits (recusado pelo upstream).

- **BLContext síncrono — concluído (2026-12-05)**: portados `core/context.h/.cpp/_p.h` (BLContext, C API, contexto nulo, virt) e o contexto raster síncrono (`raster/rastercontext`, `rasterdefs`, `renderfetchdata`, `rendertargetinfo`, `statedata`, `styledata`, `rendercommandprocsync`, `workdata` — unificado, `analyticfill.dart` removido —, `rastercontextops` completo com sinks de glyph run), exportados em `lib/blend2d.dart` junto com `BLGradient`/`BLPattern`. **Bit a bit igual ao upstream** com `BL_CONTEXT_CREATE_FLAG_DISABLE_JIT` (runtime estático, comprovado no dump; comp ops fora de SrcCopy/SrcOver dão `NOT_IMPLEMENTED` como no upstream sem JIT): 496 cenas em PRGB32/XRGB32/A8 — caps/joins, gradientes × extend × qualidade, patterns × 9 extend modes, 29 comp ops, texto/glyph runs com ABeeZee, blits, máscaras, save/restore, clip, valores inválidos, 160 aleatórias (`tool/upstream_blend2d/context_dump.cpp` → `test/data/blend2d_context.txt`, libm reproduzida; o build x86_64 difere em 2 cenas pela LUT SSE2). Portados `context_test.cpp` e a parte com BLContext do `codec_test`. AOT no M4: 16–52% do contexto C++ com pipeline de referência (overhead do contexto ~80 ns/chamada; o custo está no pipeline e no rasterizador). Quirks mantidos: `swap_styles` testando `kFetchDataFill`, release da fetch data sólida implícita após save + troca de estilo (vazamento no upstream). Pendentes: modo assíncrono (workers, filas, jobs; com `thread_count` > 0 renderiza síncrono), contexto com o pipeline JIT, máscaras não alinhadas (`NOT_IMPLEMENTED` também no upstream).

- **Desempenho, 1ª rodada (2026-12-05)**, saída bit a bit inalterada: conversor de pixels em blocos via buffers de rascunho concretos (kernels por tamanho e ordem de bytes, 24 bits lidos 4 pixels por vez, atalho RGB24/BGR24; conversões in-place com sobreposição mantêm a semântica sequencial do upstream) — BMP 24 bits 7× mais rápido (≈46% do upstream, antes ~6%). Pipeline de referência com `fetchN` em lotes, views `Uint32List` do destino, SrcOver sólido de 2 pixels por palavra de 64 bits, m == 255 sem máscara, VLoop da `fillAnalytic` em lotes de máscara e arredondamento float32 via `Float32x4`: solid-copy 3,5×, solid-over 2,5×, gradientes 1,5–2,5×, analítico 2,1×; `BLContext` passou de 16–52% para 25–74% do upstream. ADLER32 SWAR 3,4× (10 GB/s), matchfinders do deflate 4 entradas por vez (nível 1 +20–80%), `ctz` por de Bruijn, `nearby` com o truque 1,5·2^52, `cbrt` com uma view de 64 bits. Atalhos fora do upstream têm testes de equivalência (`pixelconverter_chunk_test`, `pipeline_fastpaths_test`); os benchmarks imprimem hashes que batem com `pixels_dump bench`/`pipeline_bench`. Pendentes: radial/cônico em SIMD (exato em arm64/x64, não no armv7, que zera subnormais no NEON), `fillAnalytic`/rasterizador (2,7–3× o upstream), deflate (matchfinder ~35%, decoder ~50%), codecs JPEG/PNG/QOI (40–50%), `StrokeCircle` (~30%).

- **Pipeline JIT — concluído (2026-12-05)**: `pipeline/jit/` porta linha a linha todo o `blend2d/pipeline/jit` (PipeCompiler sobre o UniCompiler, fill/fetch/compop parts com todos os operadores, FetchUtils, PipeComposer, PipeDynamicRuntime, pipedebug) numa biblioteca única (`jit.dart` + um `part` por arquivo, ~21,6 mil linhas); `tables/jittables.dart` reproduz o layout do `CommonTable` (x86/AArch64) e `pipelayout.dart` os offsets das structs (conferidos com `offsetof` do upstream). **Listagens idênticas ao upstream** (`tool/upstream_blend2d/jit_dump.cpp` → `test/data/blend2d_jit_*.txt`) em 1448 assinaturas × SSE2/SSE4.1/AVX2+FMA/AVX-512/AArch64 (só 3 PinLight AVX-512 diferem, pelo `vpblendvb zmm` inválido do upstream, desvio já documentado no UJIT). Execução (`JitPipelineCall` copia os dados para memória nativa e de volta; bits analíticos invertidos para MSB fora do x86, como o upstream lê): 3600 preenchimentos idênticos ao JIT do upstream (a64 nativo, SSE2/SSE4.1 sob Rosetta). O `BLContext` usa JIT por padrão (fallback para o runtime estático com `kDisableJit` ou sem JIT: 32 bits, arm32, riscv64), com 495/496 cenas iguais ao contexto do upstream com JIT (a restante depende do endereço do destino também no upstream). Bug do upstream provado: SrcCopy analítico em A8 varia com o alinhamento do destino. Throughput: JIT nativo 0,7–1,4× o JIT do upstream; pelo contexto, 2,7–13× o pipeline de referência Dart. Mudanças no asmjit: post-index patching do `emit_3i` A64, `finalize()` repassa `encodingOptions`, `new_vec128_f32x4/f64x2` com TypeId float, `newVecArray`/`memPtr`/`getMemConst` com offset, `VecConstTable` com structs derivados. Pendentes: execução AVX2/AVX-512 contra o upstream (máquina Windows inacessível; o CI executa AVX-512 contra a referência nos runners que o têm), evitar a cópia por chamada no contexto (imagens em memória nativa).

- **Multithread — desenho (2026-12-05)**: `doc/design_multithread.md` (pt-BR, ~20 páginas) descreve a arquitetura assíncrona do upstream (comandos de 64 bytes em filas de 256, jobs para paths/strokes/texto, flush síncrono com a thread do usuário como worker 0, fase de jobs com contador atômico + barreira, fase de bandas com a banda `b` no worker `b mod (n+1)`, arenas por lote/worker), revisa a literatura (filas lock-free, work stealing, Disruptor, atores Erlang/Akka/Pony-ORCA, reclamação de memória, futex, rasterização paralela, concorrência em Dart — `dart:ffi` não tem atômicas em `Pointer`; `dart:concurrent` aborta no 3.13.5) e propõe os dois modos: **A** (pool de isolates persistentes sobre memória nativa compartilhada, pipelines JIT chamados por endereço) e **B** (fase de bandas nativa gerada com UJIT em threads do SO; jobs em Dart; híbrido A+B como configuração final em hosts com JIT). Meta de validação: MT do port = MT do upstream com o mesmo `thread_count` (o upstream não garante MT = síncrono). Plano em fases 0–5.

- **Fundação multithread — concluída (2026-12-05)**: pixels de `BLImage` em memória nativa (`support/nativememory.dart`: `calloc` alinhado a 64, finalizer no `Uint8List`, `pixelAddress`, `createFromNativeData` com stride negativo e destroy callback como o upstream); o `JitPipelineCall` usa no lugar destino, fonte de pattern e zero buffer (agora nativo), com cópia só para dados Dart externos — o `BLContext` com JIT ficou **2–25× mais rápido** (FillRectRot 20 mil → 326 mil ops/s; antes o JIT pelo contexto era mais lento que a referência, agora é 2–5× mais rápido) e o pipeline pelo contexto iguala o pipeline isolado; o pipeline de referência perdeu 2–4% com typed data externa. `threading/` portado: atomics gerados pelo asmjit e chamados por FFI leaf (x86/ia32 com `lock`, A64 LSE ou LL/SC, fallback com 64 mutexes pthread globais para arm32/riscv64), `BLAtomic`/`BLFutex` com timeouts (futex no Linux, `WaitOnAddress`, `os_sync`/`__ulock` no macOS — adição do port, o upstream não tem futex no macOS), `BLMutex`/`BLSharedMutex`/`BLConditionVariable` em memória nativa compartilhável entre isolates, `UniqueIdGenerator` global do processo, `BLThread`/`BLThreadPool` com backend de isolates (laços futex e portável do upstream, trabalho Dart ou nativo, `warmUp`, timeout ocioso de 200 ms; backend nativo só como interface). Testes: estresse com 5 isolates, litmus MP/SB, ping-pong de futex, `threadpool_test.cpp`, saída do processo com workers ociosos. Medidas (M4): atômica 2–4 ns, ida e volta futex 2,2 µs, warm-up de isolate 0,14 ms.

- **blend2d-testing — concluído (2026-12-05)**: portados os testers de contexto (`test/blend2d/testing/`: utilities/ContextTester — o gerador de cenas aleatórias —, baseapp, simple, jit; `bl_test_context_mt` portado e pulado até existir o contexto assíncrono), `bl_test_image_io`, samples 1–8 + capi (`example/blend2d/`, com `Leaves.jpeg` e ABeeZee em `resources/`), `bl_bench` com o backend Blend2D (`benchmark/blend2d/`, mesma saída em tabelas/JSON) e `bl_generator` (na verdade um buscador de hash para os `*_tag_to_id()` do `fonttagdataids_p.h`; `tool/bl_generator.dart`, threads → isolates). Validação com os fontes do upstream compilados sem alteração (`context_tester_dump`, `samples_dump`, `image_io_dump`, `bench_dump`, libm reproduzida): **1584 execuções do `ContextTester` iguais ao upstream** (referência em todo host, JIT no AArch64; o teste JIT passa com as tolerâncias do upstream — 0, ou 2 em radial/cônico), **18/18 PNGs dos samples byte a byte iguais** (sem e com JIT), image_io idêntico, **1160 imagens do bench idênticas**, código impresso pelo generator igual ao do upstream. Bug do upstream comprovado e mantido: o generator busca o segundo hash com `mulOp2` (+13<<shift) mas gera tabela e código sem o termo (`script_tag_to_id()` perde 11/173 tags). Bench AOT no M4: 37,7% do upstream sem JIT (22–60% por teste); com JIT 8,3% (2% em 8x8 até ~13% em 256x256) — o gargalo é o custo fixo por chamada do `BLContext` em Dart (~0,5–1 µs contra ~10 ns no C++), próximo alvo de desempenho. Pendentes: backends MT do bench e `bl_test_context_mt` (dependem do contexto assíncrono).

- **Desempenho, 2ª rodada — compressão e codecs (2026-12-05)**, saída bit a bit inalterada. Achados do Dart AOT: setters de `ByteData` são chamadas despachadas (os getters são inlinados), então as gravações passaram a ser por byte ou por views `Uint64List` alinhadas; valores vivos através de qualquer chamada dentro de um laço, mesmo rara, são recarregados da pilha a cada iteração, então os laços quentes ficaram sem chamadas. Resultados (tempo de CPU, melhor de 24, contra o upstream medido igual): filtro inverso PNG otimizado (local por canal, Paeth sem desvios, Up de 8 em 8 bytes; escolhido por `init_func_table()` no papel das versões SIMD) — PNG Paeth 2048² **36% → 64%** do upstream; JPEG (IDCT com `(v << 32) >> (32 + n)` e clamp sem desvios, YCbCr com clamp por tabela, `upsample2x2` gravando 8 saídas por palavra) baseline 34–35% → 36–39%, progressivo 47% → 49%; QOI 40% → 52%; deflate (laços de parse sem chamadas, sequências em `Uint64List`, decoder gravando por `Uint64List`) encode níveis 1–6 em 36–51%, decode 47–58%. Equivalências em `codec_fastpaths_test`. Pendentes: pressão de registradores nos laços do deflate, leitor de bits do JPEG progressivo em locais, fusão upsample+cor, BMP RLE.

- **Multithread, modo B (Fase 3 + backend nativo da Fase 4) — concluído (2026-12-05)**: rasterizador analítico (`prepare`, `advanceToY`, `rasterize<OPTIONS>`), `fill_analytic` síncrono e fase de bandas assíncrona (`process_band` + `CommandProcAsync` completo, `init_box_u_8bpc_24x8`) **gerados com o UJIT** para x86-64/AArch64 em `raster/native/`, chamando os `fill_func` JIT direto do código gerado (bits na ordem que os pipelines leem, sem inversão). Paridade: 3000/3000 linhas, 662/662 fills (células/bits/máscaras) e 496/496 cenas com o `fill_analytic` nativo (opt-in `NativeBandConfig.syncAnalyticFill`); fase de bandas com 1/2/4 workers (`NativeBandRenderer`, ponte até a Fase 1) 495/496 iguais ao síncrono — `blit_7` reproduz o `fillBoxMaskA` assíncrono do upstream, que ignora o alpha global (a confirmar com dumps MT do upstream). `BLNativeThreadBackend` (`threading/nativethread.dart`): threads do SO (`pthread_create`+`detach`/`CreateThread`) rodando o laço futex do upstream gerado com o UJIT, shims de futex por SO, `isb`, timeout ocioso, pool global; hosts sem JIT de 64 bits ficam no síncrono/modo A. Atomics de ARM32 (`ldrex`/`strex`/`dmb`) e RISC-V (AMO `.aqrl`, `lr`/`sc`, `fence`) com os novos assemblers no lugar dos mutexes (goldens desmontados pelo LLVM). Desempenho (`tool/bench_blend2d_native_bands.dart`, 512×512): `fill_analytic` nativo 1,0–2,1× o síncrono; bandas nativas com 1 worker até 4,8× (FillRectU 481k → 2,33M ops/s); com threads mais 1,1–1,5× (até 4× em blits escalados), limitado pelo produtor Dart (gravação, edge builder, stroker, texto) — próximo ganho: jobs fora do produtor (variantes B2/B3 do design). Detalhes em `doc/design_multithread.md` §13.

- **Multithread, modo A (fases 0.3/1/2) e integração com o modo B — concluído (2026-12-05)**: `EdgeArena` numa região nativa reservada com uma fatia por worker (`support/virtualmemory.dart`; índices válidos em todos os isolates; vetores divididos nos mesmos pontos do upstream). Contexto assíncrono do upstream portado fielmente (`RenderBatch`, filas, `RenderCommand`, `RenderJob*`, `JobProc`, `CommandProcAsync`, `WorkerProc`, `WorkerManager`, `WorkerSynchronization` futex e portável, estados compartilhados, ramos `kAsync` do `rastercontext`), tudo em memória nativa com layout único `raster/mtlayout.dart` (101 offsets conferidos com `offsetof()` do upstream; `nativebatchlayout.dart` deriva dele). `BLContextCreateInfo.threadCount` ativa o modo assíncrono; `threadingBackend`: isolates do pool global (modo A — pipelines JIT por endereço, referência com `FetchData` decodificada) ou, com `kNativeThreads`/`kAuto` com JIT, a fase de bandas gerada em threads nativas sobre o mesmo `RenderBatch` (modo B, variante B1); `BLContext.warmUpThreads()`. **Paridade MT com o upstream MT** (`context_dump` com `CONTEXT_DUMP_THREADS`, 98 cenas novas de MT): com 1/2/4/8 threads, 593/593 cenas de referência iguais nos três formatos (só `mt_size_1` fora — UB do upstream), JIT a64 iguais nos dois modos (A8 com threads nativas pulado: `rnd57`/4 threads oscila, suspeita de alinhamento do SrcCopy A8 do JIT); teste de caos sem diferenças; o upstream MT só difere do síncrono no `FillBoxMaskA` com alpha global (confirmado). **Dois bugs do upstream provados e corrigidos** (patches em `tool/upstream_blend2d/patches/`, dados MT gerados com o upstream corrigido): `revert_edge_builder` não restaurava o fim do bloco da arena (SIGSEGV em `mt_state_2`) e `SyncWorkState` não restaurava `_clip_box_i` (saída dependente do escalonamento). Escala (formas de 128 px, 8 threads, JIT): port 3,5–6,2× contra 3–4,5× do upstream; FillRectA 1,67 M ops/s (upstream 1,61 M); texto e formas pequenas limitados pela thread do usuário em Dart. Pendentes: B2 (jobs em isolates + bandas nativas), B3 (lotes em pipeline), `flushAsync`, texto nos workers, auditoria de alocação/pausas de GC, robustez do `detach` contra exceções. Ver `doc/design_multithread.md` §14.

- **Correções do modo B achadas pelo CI (2026-12-05)**: (1) `Environment.aarch64()` usa a ABI do host (a Apple reserva x18), então o código a64 registrado diferia em hosts não macOS — alvos explícitos `a64` (Apple) e `a64-linux` em `native_band_code`; (2) os shims de futex pegavam o endereço de uma área de pilha com o `lea` do UniCompiler, que no AArch64 usa o registrador virtual da área (sem tipo: assert do RA no linux-arm64) — agora usam o `load_address_of()` do upstream (`adr dst, mem` → `add dst, sp, off`), e `nativethread_codegen_test` monta os shims para todo alvo e backend de futex em qualquer host; (3) a ponte `NativeBandRenderer` mantém vivos os pixels das fontes de pattern até o fim do lote (memória nativa liberada por finalizer; um GC no meio do lote fazia a cena `pat_e2_q0` falhar às vezes).

- **Desempenho, 3ª rodada — custo fixo por chamada do `BLContext` (2026-12-05)**, saída bit a bit inalterada. O profile AOT (`sample` + `llvm-symbolizer` sobre `--save-debugging-info`) mostrou que o `JitPipelineCall` gastava ~1 µs por chamada (offsets em `Map<String,int>`, structs zeradas por `fillRange` e gravadas por setters de `ByteData`, `Map.identity()` e cópia da LUT a cada chamada, closure nova por lookup). Agora: offsets constantes (conferidos com `PipeLayout.p64`), stores via `Pointer` num bloco nativo zerado só quando muda o tipo de fill/fetch, FFI `isLeaf` vinculado uma vez por pipeline, LUT copiada só quando o `BLGradientLUT` muda; no AArch64 o rasterizador grava os bits MSB-first para pipelines JIT (o `BitOrder::kPrivate` do upstream) em vez de inverter a banda duas vezes; mask commands do BoxU copiados só até o último grupo; caixas de rascunho em vez de alocações por chamada; endereço nativo das imagens em cache. **Problema de desempenho do upstream comprovado**: o caminho síncrono nunca reseta o bounding box do `EdgeStorage`, e cada fill analítico percorre as bandas de todos os anteriores; o port mantém a caixa (ela decide códigos de retorno) mas o `fill_analytic` usa os limites das arestas do fill atual (`fillY0/fillY1`). `bl_bench` com JIT, média geométrica port/upstream: **27,6% → 41,2%** (8x8), 35,3% → 48,4% (32x32), 49,6% → 61,5% (128x128); soma 12,8% → 35,0% a 8x8; FillRectA 8x8 de 1,5k para 15,3k calls/ms (upstream 55k). Sem JIT: 31,0% → 33,9% a 8x8. `BL_NOJIT=1` mede sem JIT. Pendentes: interpolação de LUT (~65% de um gradiente pequeno), `EdgeSource` despachado por vértice, `rasterize`, stroker e texto; resta ~65 ns por chamada contra ~18 ns no C++, espalhados.

- **Multithread, fase 5 — B2, B3, `flushAsync`, texto nos workers e robustez — concluído (2026-12-06)**: `BLContextThreadingBackend.kHybrid` (B2: isolates fazem a fase de jobs com a barreira do upstream, bandas geradas nas threads nativas; `kAuto` escolhe B2 quando há isolates aquecidos — desvio do §7.4: as threads nativas acordam após a barreira de jobs, porque o scratch delas depende dos vetores de arestas do lote), `BLContextCreateInfo.pipelinedBatches` (B3: dois storages de lote e duas fatias de arestas; o lote N renderiza nas threads nativas enquanto o produtor grava N+1), `BLContext.flushAsync()` (aviso do último worker por `NativeCallable.listener`). **Port fiel do `RenderJob_TextOp`**: shaping e arestas de texto no worker (isolates reconstroem a fonte de um registro nativo + cópia nativa dos dados, cache por unique id). **Paridade**: A, B1, B2 e B3 iguais ao upstream MT JIT com o mesmo N, agora com A8 em threads nativas (o `rnd57` não reproduz mais: 0 diferenças em 2238 renderizações); `mt_rnd3` A8 é **não determinístico no próprio upstream** (2/10 e 8/10 resultados distintos com 2 e 4 threads; o port produz o mesmo conjunto). Robustez: flush com exceção nunca deixa barreira pendente (gerenciador "broken"), `detach` sempre desanexa e só libera memória com workers ociosos (gancho de teste `BLRasterMtDebug.throwInFlush`). Auditoria (`tool/audit_blend2d_mt_alloc.dart`): fase de bandas sem alocação em regime; jobs alocam no stroker/shaping (código compartilhado); com texto, 1–3% do tempo em GC. Escala com 8 threads (32 px): texto 1,4× (B1) → 2,8× (B2)/3,4× (B3) contra 2,8× do upstream; strokes 1,8× → 4,3× (upstream 3,0×); FillRectA 7,7× com B3 (upstream 1,9×); texto em números absolutos de ~15% para 35–41% do upstream. Ver `doc/design_multithread.md` §15.

### Estado ao fim de 2026-12-05
- Concluídos hoje: `BLFontManager` + testes de fontes + corpus PNG/BMP, `BLContext` síncrono, 1ª rodada de desempenho, pipeline JIT ligado ao `BLContext`. Suíte nativa: 31044 testes.
- Próximos passos: (1) ~~imagens em memória nativa~~ e ~~custo fixo por chamada~~ (3ª rodada: 41% do upstream com JIT a 8x8) — restam LUT, edge builder, rasterize, stroker e texto; (2) ~~modo assíncrono do contexto~~ (feito: modos A e B) — agora B2/B3, texto nos workers; (3) desempenho restante (rasterizador/`fillAnalytic`, deflate, codecs, stroke, radial/cônico); (4) execução AVX2/AVX-512 do JIT contra o upstream quando a máquina Windows voltar; (5) partes restantes do `core/` (`BLFile`/mmap, filesystem completo) e demos/samples do `blend2d-testing`.

### Estado ao fim de 2026-11-29
- Portados e validados contra o upstream compilado: núcleo/support, geometria/path/stroker, compressão/unicode, rasterizador analítico, pipeline de referência + gradientes/patterns, codecs (BMP/QOI/PNG/JPEG) e fontes/OpenType. Suítes: nativo 30401 testes, Blend2D no Rosetta x64 415.
- Próximos passos (ordem sugerida):
  1. `BLContext` + `raster/rastercontext` (estado, comandos, `fill_*`/`stroke_*`, clip, sync primeiro; workers/threading depois), ligando rasterizador + pipeline de referência — e o `codec_test` completo, que desenha com `BLContext`.
  2. Pipeline JIT (`pipeline/jit/`) sobre o UJIT do port do asmjit (`pipecompiler`, `fillpart`, `fetch*part`, `compoppart`, `pipecomposer`), comparando listagens/saídas com o upstream.
  3. `BLFontManager`; testes unitários de fontes restantes; corpus PNG/BMP feito à mão.
  4. Desempenho: pixel converter (BMP ~6% do upstream), hot loops do pipeline de referência (radial 21%), encoder deflate níveis 1–6, stroke, glyf SIMD.

## 🧪 Status de Testes / Crash

**Data**: 27 Dezembro 2025  
**Crash**: `test/blend2d/pipeline_src_over_test.dart` (Windows x64, Dart 3.6.0)
- CRASH ao executar pipeline JIT (PC dentro do stub JIT) ao fazer load do dst pixel.
- O mesmo stub funciona quando `globalAlpha == 0` (early-return) e falha quando percorre o loop.
- Executando via Docker Linux x64: sem crash, mas divergencia em pixels e falhas de alpha.

**Falhas de testes (Linux x64/Docker)**:
- `blend2d_context_test.dart`: `BLContext globalAlpha fill` (alpha sai 0).
- `blend2d_pipeline_alpha_test.dart`: casos alpha 0.0 e 0.5 falham.

**Hipotese atual**: nao parece ser alocacao de memoria (load simples via JIT funciona), mais provavel erro de pipeline JIT/ABI/registros.

---

## 📊 Status Atual da Portação

### ✅ Implementado (baseline)

**Pipeline Backends:**
- ✅ Reference Dart (`pipeline_reference.dart`): PRGB32/XRGB32/A8, global alpha e mask
- ✅ Reference Bytes (`pipeline_reference_bytes.dart`): Uint8List/ByteData (JS compat)
- ✅ JIT X86-64 (`pipeline_compiler.dart`): copy/fill/src-over PRGB32
- ✅ JIT A64 (`pipeline_compiler.dart`): copy/fill/src-over PRGB32
- ✅ Tipos condicionais (`pipeline_types.dart`): PipelineMask (Pointer/Uint8List)

**Operações Compositing:**
- ✅ `CompOp_SrcCopy` (copy/blit)
- ✅ `CompOp_SrcOver` (sem global alpha/mask no JIT, completo na reference)
- ✅ Formula: `Dca' = Sca + Dca * (1 - Sa)`; otimizações para `Sa==0` e `Sa==255`

### 🚧 Faltando (análise do C++ original)

---

## 🗂️ Mapeamento Estrutural (C++ → Dart)

Análise de `referencias/blend2d-master/blend2d`:

### 📁 **Core** (`core/` → 134 arquivos)

Blend2D possui um vasto módulo Core com tipos fundamentais que ainda NÃO estão em `lib/src/blend2d`:

| Componente C++ | Arquivo Original | Status Dart | Prioridade |
|----------------|------------------|-------------|------------|
| **API/Globals** | `api.h` (1908 linhas) | ❌ Não portado | 🔴 Alta |
| **Array** | `array.h`, `array.cpp` | ❌ | 🟡 Média |
| **BitArray** | `bitarray.h`, `bitarray.cpp` | ❌ | 🟡 Média |
| **BitSet** | `bitset.h`, `bitset.cpp` (134 KB) | ❌ | 🟢 Baixa |
| **Context** | `context.h` (213 KB), `context.cpp` (81 KB) | ❌ | 🔴 **CRÍTICO** |
| **Font** | `font.h`, `fontface.h`, `fontdata.h` | ❌ | 🟡 Média |
| **Geometry** | `geometry.h` (paths, shapes) | ❌ | 🔴 Alta |
| **Gradient** | `gradient.h`, `gradient.cpp` | ❌ | 🔴 Alta |
| **Image** | `image.h`, `image.cpp` | ❌ | 🔴 **CRÍTICO** |
| **ImageCodec** | `imagecodec.h`, codecs (BMP/PNG/JPEG) | ❌ | 🟡 Média |
| **Matrix** | `matrix.h`, `matrix_sse2.cpp`, `matrix_avx.cpp` | ❌ | 🔴 Alta |
| **Object** | `object.h` (54 KB), `object_p.h` (ref counting) | ❌ | 🔴 **CRÍTICO** |
| **Path** | `path.h` (57 KB), `path.cpp` (84 KB) | ❌ | 🔴 **CRÍTICO** |
| **PathStroke** | `pathstroke.cpp` (33 KB) | ❌ | 🟡 Média |
| **Pattern** | `pattern.h`, `pattern.cpp` | ❌ | 🔴 Alta |
| **PixelConverter** | `pixelconverter.h`, SIMD variants | ❌ | 🟡 Média |
| **RGBA** | `rgba.h` | ❌ | 🔴 Alta |
| **Runtime** | `runtime.h`, `runtime_p.h` | ❌ | 🔴 Alta |
| **String** | `string.h`, `string.cpp` | ❌ | 🟢 Baixa |
| **Var** | `var.h` (variant type) | ❌ | 🟡 Média |

**⚠️ CRÍTICO**: `BLContext` é o componente central de rendering (213 KB de API). Sem ele, não há interface de desenho de alto nível.

---

### 📁 **Pipeline** (`pipeline/` → reference + jit)

| Componente | Arquivos C++ | Status Dart | Ação Necessária |
|------------|--------------|-------------|-----------------|
| **Reference - CompOp** | `compopgeneric_p.h` | ⚠️ Parcial | Adicionar CompOp_Plus, CompOp_Multiply, etc. |
| **Reference - Fetch** | `fetchgeneric_p.h` (40 KB) | ❌ | Portar fetchers (gradient, pattern) |
| **Reference - Fill** | `fillgeneric_p.h` (12 KB) | ❌ Parcial | Rect/span fills avançados |
| **Reference - Pixel** | `pixelgeneric_p.h` (34 KB) | ❌ | Operações pixel SIMD emuladas |

---

## ✅ Ajustes Recentes (Blend2D)

- A64 JIT: apply de constantes (width/height/stride/color) antes do emit de cada op.
- Removidos fallbacks que transformavam `globalAlpha==0` em `255` no JIT.

---

## 🧩 ARM64 / AArch64

- Dockerfile dedicado: `docker/linux-arm64-test.Dockerfile` (rodar com `--platform linux/arm64`).
- Objetivo imediato: estabilizar pipeline A64 e reproduzir testes de alpha no ARM.
| **JIT - CompOpPart** | `compoppart.cpp` (153 KB) | ❌ | Geração JIT de 30+ comp ops |
| **JIT - FetchGradient** | `fetchgradientpart.cpp` (48 KB) | ❌ | JIT de gradientes lineares/radiais/cônicos |
| **JIT - FetchPattern** | `fetchpatternpart.cpp` (80 KB) | ❌ | JIT de patterns com extend modes |
| **JIT - FetchSolid** | `fetchsolidpart.cpp` | ❌ | Fetch de cores sólidas otimizado |
| **JIT - FillPart** | `fillpart.cpp` (60 KB) | ❌ | JIT de preenchimentos analíticos |
| **JIT - PipeCompiler** | `pipecompiler.cpp`, `pipecompiler_p.h` (15 KB) | ⚠️ Básico | Expandir para full composer |
| **JIT - PipePrimitives** | `pipeprimitives_p.h` (16 KB) | ❌ | Primitivas SIMD (unpack, pack, lerp) |
| **JIT - FetchUtils** | `fetchutils*.cpp` (~200 KB total) | ❌ | Utilitários de interpolação bilinear, pixel gather |

**Pipeline Runtime:**
- `pipedefs.cpp` (25 KB): definições de formatos e flags
- `piperuntime.cpp`, `piperuntime_p.h`: dispatch dinâmico

---

### 📁 **Raster** (`raster/` → 31 arquivos)

Motor de rasterização (analítico anti-aliased):

| Componente | Arquivo C++ | Tamanho | Status |
|------------|-------------|---------|--------|
| **RasterContext** | `rastercontext.cpp` | 208 KB | ❌ **CRÍTICO** |
| **AnalyticRasterizer** | `analyticrasterizer_p.h` | 39 KB | ❌ |
| **EdgeBuilder** | `edgebuilder_p.h` | 82 KB | ❌ |
| **EdgeStorage** | `edgestorage_p.h` | 5 KB | ❌ |
| **RenderCommand** | `rendercommand*.cpp` | ~25 KB | ❌ |
| **WorkerManager** | `workermanager.cpp` | 5 KB | ❌ |

Este módulo **não existe** no port Dart atual.

---

### 📁 **Geometry** (`geometry/` → 6 arquivos)

| Arquivo | Função | Status |
|---------|---------|--------|
| `bezier_p.h` | Curvas Bézier (34 KB) | ❌ |
| `commons_p.h` | Utilitários geométricos | ❌ |
| `tolerance_p.h` | Tolerâncias de aproximação | ❌ |
| `sizetable.cpp` | Tabelas de tamanhos | ❌ |

---

### 📁 **OpenType** (`opentype/` → 29 arquivos)

Parser/layout de fontes OpenType/TrueType:

| Componente | Arquivos | Status |
|------------|----------|--------|
| **CFF Parser** | `otcff.cpp` (83 KB) | ❌ |
| **CMAP** | `otcmap.cpp` (27 KB) | ❌ |
| **GLYF (glyphs)** | `otglyf.cpp` + SIMD (76 KB total) | ❌ |
| **Kern** | `otkern.cpp` (28 KB) | ❌ |
| **Layout (GSUB/GPOS)** | `otlayout.cpp` (171 KB) | ❌ |
| **Metrics** | `otmetrics.cpp` | ❌ |
| **Name Table** | `otname.cpp` | ❌ |

---

### 📁 **Codec** (`codec/` → 10 arquivos)

Codecs de imagem:

- `bmpcodec_p.h` ❌
- `jpegcodec_p.h`, `jpegops_p.h`, `jpeghuffman_p.h` ❌
- `pngcodec_p.h`, `pngops_p.h`, SIMD impl ❌
- `qoicodec_p.h` ❌

---

### 📁 **Compression** (`compression/` → 12 arquivos)

Deflate e checksums (para PNG):

- `deflatedecoder*.cpp` ❌
- `deflateencoder*.cpp` ❌
- `checksum_p.h`, adler32/crc32 SIMD ❌

---

### 📁 **SIMD** (`simd/` → ?)

Wrappers SIMD multi-arch (SSE2, AVX2, NEON):

- Provavelmente 20+ headers
- **Estratégia Dart**: usar SIMD quando disponível via `dart:ffi` + bibliotecas nativas, ou emular na reference

---

### 📁 **Threading** (`threading/` → ?)

Multi-threading para rendering assíncrono.

---

## 🎯 Prioridades de Implementação

### **Phase 1: Core Rendering Essentials** (🔴 Crítico)

1. **BLImage** (`core/image.h/.cpp`):
   - Representação de bitmap em memória
   - Create/destroy/access pixel data
   - Formatos: PRGB32, XRGB32, A8
   
2. **BLContext** (`core/context.h/.cpp`):
   - API de desenho 2D (fill, stroke, blit)
   - Estado (transform, clip, opacity)
   - Despacho para pipeline JIT ou reference
   
3. **BLPath** (`core/path.h/.cpp`):
   - Comandos de path (moveTo, lineTo, curveTo, close)
   - Geometrias básicas (rect, circle, ellipse)
   - Transformações
   
4. **BLMatrix2D** (`core/matrix.h`):
   - Transformações afim 2D
   - Versões SIMD (AVX, SSE2) → Dart: FFI ou reference
   
5. **BLGradient** (`core/gradient.h`):
   - Linear, radial, conic gradients
   - Color stops
   
6. **BLPattern** (`core/pattern.h`):
   - Padrões baseados em imagem
   - Extend modes (pad, repeat, reflect)

### **Phase 2: Pipeline Expansion** (🟡 Alta)

7. **CompOps adicionais** (reference d primeiro, JIT depois):
   - Plus, Multiply, Screen, Overlay, Darken, Lighten...
   - ~30 modos de compositing no total
   
8. **Fetch de Gradientes** (reference):
   - Linear interpolation
   - Radial (circular/elliptical)
   - Conic (angular)
   
9. **Fetch de Patterns** (reference):
   - Affine transform sampling
   - Bilinear filtering
   - Extend modes
   
10. **JIT FetchGradientPart/FetchPatternPart**:
    - Geração de código otimizado para interpolação
    - SIMD loops (AVX2 para X86, NEON para ARM)

### **Phase 3: Rasterização** (🔴 Crítico para qualidade)

11. **AnalyticRasterizer** (`raster/analyticrasterizer_p.h`):
    - Scan conversion analítico (anti-aliasing de alta qualidade)
    - Alternativa: rasterizador scanline simples primeiro
    
12. **EdgeBuilder** (`raster/edgebuilder_p.h`):
    - Construção de listas de bordas de paths
    
13. **RasterContext** (`raster/rastercontext.cpp`):
    - Implementação concreta de BLContext para raster
    - Integração com pipeline

### **Phase 4: Fontes** (🟡 Média)

14. **BLFont/BLFontFace** (`core/font*.h`):
    - Carregamento de fontes TrueType/OpenType
    - Métricas
    
15. **OpenType Parser** (`opentype/`):
    - CMAP (Unicode → Glyph ID)
    - GLYF (contornos de glifos)
    - GSUB/GPOS (substituições e posicionamento)
    
16. **GlyphBuffer** (`core/glyphbuffer.h`):
    - Shaping de texto
    - Integração com BLContext::fillText()

### **Phase 5: Codecs e Utilitários** (🟢 Baixa prioridade)

17. **Image Codecs** (`codec/`):
    - PNG encoder/decoder (com Deflate)
    - JPEG decoder
    - BMP codec
    - QOI codec
    
18. **Containers** (`core/array.h`, `core/string.h`):
    - Substituir por equivalentes Dart (`List`, `String`)
    
19. **FileSystem** (`core/filesystem.h`):
    - Usar `dart:io` diretamente

---

## 🔍 Análise: CompOp SrcOver (Referência)

**C++ Reference** (`pipeline/reference/compopgeneric_p.h`):
```cpp
// Dca' = Sca + Dca.(1 - Sa)
// Da'  = Sa  + Da .(1 - Sa)
static BL_INLINE PixelType op_prgb32_prgb32(PixelType d, PixelType s) noexcept {
  return s + (d.unpack() * Repeat{PixelOps::Scalar::neg255(s.a())}).div255().pack();
}
```

**Dart Atual** (`pipeline_compiler.dart`):
```dart
// s + d * (255 - sa) / 255
final inv = 255 - sa;
final rb = (d & 0x00FF00FF) * inv;
final ag = ((d >> 8) & 0x00FF00FF) * inv;
// ... muldiv255 rounding ...
```

✅ **Correto**: mesma fórmula, mesma aritmética inteira 8-bit com divisão por 255.  
⚠️ **Limitações**:
- Dart JIT: Não suporta global alpha nem masks (C++ suporta via `op_prgb32_prgb32(d, s, m)`)
- Dart JIT: Não suporta A8/XRGB32 variant PATHS
- Dart Reference: ✅ Suporta alpha/masks/formatos

**Próximos Passos**:
1. Adicionar variante `_emitSrcOverWithMask()` no JIT X86/A64
2. Adicionar paths para A8 (1 byte/pixel) e XRGB32 (força alpha=255)
3. Unroll loops para widths fixos (1-4 pixels)

---

## 📋 Checklist de Implementação

### Infraestrutura Base

- [ ] `BLObjectCore` e ref-counting (`object.h`)
- [ ] `BLResult` e códigos de erro (`api.h`)
- [ ] `BLRuntime` (`runtime.h`)
- [ ] `BLVar` (variant type)

### Tipos Geométricos

- [ ] `BLPoint`, `BLPointI`
- [ ] `BLSize`, `BLSizeI`
- [ ] `BLBox`, `BLBoxI`
- [ ] `BLRect`, `BLRectI`
- [ ] `BLRoundRect`
- [ ] `BLCircle`, `BLEllipse`, `BLArc`
- [ ] `BLLine`, `BLTriangle`
- [ ] `BLPath` (commands: move, line, quad, cubic, arc, close)
- [ ] `BLMatrix2D` (affine transform)

### Styling

- [ ] `BLRgba`, `BLRgba32`, `BLRgba64`
- [ ] `BLGradient` (linear, radial, conic)
- [ ] `BLGradientStop`
- [ ] `BLPattern`

### Imaging

- [ ] `BLImage` (create, getData, formats)
- [ ] `BLImageData` (pixels, stride, format)
- [ ] `BLImageCodec`, `BLImageDecoder`, `BLImageEncoder`
- [ ] `BLPixelConverter`
- [ ] Codecs: PNG, JPEG, BMP, QOI

### Rendering Context

- [ ] `BLContext` (create, setters, begin, end)
- [ ] `BLContextCreateInfo`
- [ ] `BLContextState` (save/restore stack)
- [ ] Métodos de desenho:
  - [ ] `fillAll()`
  - [ ] `fillRect()`, `fillCircle()`, `fillPath()`
  - [ ] `strokeRect()`, `strokeCircle()`, `strokePath()`
  - [ ] `blitImage()`
  - [ ] `fillText()`, `strokeText()`
- [ ] Propriedades:
  - [ ] `setFillStyle()`, `setStrokeStyle()`
  - [ ] `setGlobalAlpha()`
  - [ ] `setCompOp()`
  - [ ] `setTransform()`, `translate()`, `rotate()`, `scale()`
  - [ ] `setClip()`
  - [ ] `setStrokeWidth()`, `setStrokeCap()`, `setStrokeJoin()`

### Pipeline (Reference)

- [ ] CompOps (30+ modos):
  - [x] SrcCopy
  - [x] SrcOver
  - [ ] SrcIn, SrcOut, SrcAtop
  - [ ] DstCopy, DstOver, DstIn, DstOut, DstAtop
  - [ ] Xor, Plus, Minus, Multiply, Screen
  - [ ] Overlay, Darken, Lighten, ColorDodge, ColorBurn
  - [ ] HardLight, SoftLight, Difference, Exclusion
- [ ] Fetch modes:
  - [ ] FetchSolid (cor sólida)
  - [ ] FetchGradient (linear, radial, conic)
  - [ ] FetchPattern (affine, bilinear)
- [ ] Fill modes:
  - [ ] FillRect (solid, gradient, pattern)
  - [ ] FillAnalytic (scan conversion com coverage)

### Pipeline (JIT)

- [ ] JIT X86:
  - [x] Copy PRGB32
  - [x] Fill PRGB32
  - [x] SrcOver PRGB32 (básico)
  - [ ] SrcOver PRGB32 + global alpha
  - [ ] SrcOver PRGB32 + mask
  - [ ] SrcOver A8, XRGB32
  - [ ] Outros CompOps (Plus, Multiply, Screen...)
  - [ ] FetchGradientPart (linear, radial)
  - [ ] FetchPatternPart
- [ ] JIT A64:
  - [x] Copy PRGB32
  - [x] Fill PRGB32
  - [x] SrcOver PRGB32 + alpha/mask
  - [ ] CompOps adicionais
  - [ ] Gradientes e patterns

### Rasterização

- [ ] EdgeBuilder (path → edges)
- [ ] AnalyticRasterizer (anti-aliasing)
- [ ] RasterContext (integration)
- [ ] WorkerManager (multi-threading opcional)

### Fontes

- [ ] `BLFont`, `BLFontFace`, `BLFontData`
- [ ] `BLFontFeatureSettings`, `BLFontVariationSettings`
- [ ] `BLGlyphBuffer` (shaping)
- [ ] `BLFontManager`
- [ ] OpenType:
  - [ ] CMAP parser
  - [ ] GLYF parser (contornos TrueType)
  - [ ] CFF parser (contornos PostScript)
  - [ ] GSUB (substituições)
  - [ ] GPOS (posicionamento)
  - [ ] Kern tables

### Otimizações e Utilitários

- [ ] PixelConverter (SIMD: SSE2, AVX2, NEON ou emulado)
- [ ] Matrix SIMD (AVX, SSE2 ou reference)
- [ ] Inline assembly helpers (via AsmJit JIT)
- [ ] Pipeline caching (cacheKey → JitFunction)
- [ ] Unroll especializado (width=1,2,3,4 pixels)
- [ ] Stride-aligned loops

---

## 🛠️ Próximos Passos Imediatos

### Curto Prazo (esta semana)

1. **BLImage básico**:
   - Criar `lib/src/blend2d/image.dart`
   - `class BLImage { Pointer<Uint8> data; int width, height, stride; BLFormat format; }`
   - `create()`, `destroy()`, `getData()`

2. **BLContext scaffold**:
   - `lib/src/blend2d/context.dart`
   - Estado mínimo (transform, fillStyle, strokeStyle)
   - `fillRect()`, `blitImage()` delegando para pipeline atual

3. **Pipeline: global alpha/mask no JIT X86**:
   - Adicionar parâmetros `globalAlpha`, `maskPtr`, `maskStride` em `_emitSrcOver()`
   - Emitir código que multiplica `Sa` por `globalAlpha` antes de blend
   - Testar com `globalAlpha=128` (50% opacity)

4. **Testes**:
   - `blend2d_image_test.dart` (create, getData)
   - `blend2d_context_test.dart` (fillRect, blitImage)
   - `blend2d_pipeline_alpha_test.dart` (global alpha correctness)

### Médio Prazo (próximas 2 semanas)

5. **BLPath**:
   - `lib/src/blend2d/path.dart`
   - `moveTo()`, `lineTo()`, `quadTo()`, `cubicTo()`, `close()`
   - `addRect()`, `addCircle()`, `addEllipse()`
   - Representação: `List<PathCmd>`, `List<double> points`

6. **BLGradient e BLPattern**:
   - `lib/src/blend2d/gradient.dart`, `pattern.dart`
   - Reference fetch implementation (scalar)

7. **RasterContext inicial**:
   - Scanline rasterizer simples (sem anti-aliasing analítico primeiro)
   - `EdgeBuilder` simplificado

8. **CompOps adicionais** (reference):
   - `CompOp_Plus`, `CompOp_Multiply`, `CompOp_Screen`

### Longo Prazo (próximos 3 meses)

9. **AnalyticRasterizer**:
   - Anti-aliasing de alta qualidade
   - Port do algoritmo C++ (~40 KB)

10. **Fontes OpenType**:
    - Parser de CMAP, GLYF
    - Shaping básico (sem GSUB/GPOS)
    - `BLContext::fillText()`

11. **JIT otimizações**:
    - FetchGradientPart (SIMD)
    - FetchPatternPart (SIMD)
    - CompOps SIMD (unpack 4 pixels, blend paralelo)

12. **Codecs**:
    - PNG decoder/encoder
    - JPEG decoder

---

## 📚 Referências Técnicas

**Composition Operators**: https://www.w3.org/TR/compositing-1/  
**Blend2D Docs**: https://blend2d.com/doc/  
**Anti-Aliasing**: "A Pixel is NOT a Little Square" (Alvy Ray Smith)  
**Scanline Rasterization**: Bresenham, Pitteway-Watkinson  

**Arquivos Críticos para Estudar**:
- `blend2d/core/context.cpp` (208 KB) - entry point do rendering
- `blend2d/raster/rastercontext.cpp` (208 KB) - implementação concreta
- `blend2d/pipeline/jit/compoppart.cpp` (153 KB) - JIT de 30+ comp ops
- `blend2d/pipeline/reference/fetchgeneric_p.h` (40 KB) - fetchers scalar

---

**Última Atualização**: 27 Dezembro 2025  
**Próxima Revisão**: Após implementar BLImage + BLContext básico
