# Design: renderização multithread do `BLContext` (isolates e threads nativas)

**Status**: proposta (2026-12-05); implementação registrada nas §13 (modo B) e §14 (fases 0.3, 1, 2 e integração).
**Escopo**: o modo assíncrono do contexto raster do Blend2D (`thread_count > 0` em `BLContextCreateInfo`) no port Dart, em dois modos de execução pedidos pelo dono do projeto:

- **Modo A — isolates com memória nativa compartilhada.** Workers são isolates Dart do mesmo grupo. Comandos, jobs, arestas e pixels ficam em memória nativa (`malloc`/`mmap`), visível a todos os isolates do processo. A coordenação usa atomics e espera/despertar por endereço (futex), chamados via FFI.
- **Modo B — threads nativas do SO** (pthreads/Win32) rodando código nativo gerado pelo asmjit. Os pipelines JIT já são nativos. Este documento define o que mais precisa virar nativo (rasterizador de bandas, laço de bandas, laço do worker) e como o Dart entrega trabalho a essas threads.

**Fontes**: `referencias/blend2d-master/blend2d/raster/` (`rastercontext.cpp`, `renderbatch_p.h`, `renderqueue_p.h`, `rendercommand_p.h`, `rendercommandprocasync_p.h`, `renderjob_p.h`, `renderjobproc_p.h`, `workermanager*`, `workerproc.cpp`, `workersynchronization*`, `workdata*`) e `blend2d/threading/` (`thread.cpp`, `threadpool.cpp`, `futex*`). O estado do port está em `doc/roteiro_blend2d.md`.

---

## 0. Resumo executivo

1. **Portar a arquitetura do upstream como ela é**, porque é ela que torna a saída determinística e independente do escalonamento:
   - lotes de comandos gravados por um único produtor;
   - uma fase de jobs (geometria → arestas) distribuída por um contador `fetch_add`;
   - uma barreira;
   - uma fase de bandas em que a banda `b` pertence sempre ao worker `b mod (n+1)` e cada banda executa os comandos na ordem de gravação.

   Não há fila concorrente genérica, nem work stealing, nem reclamação de memória lock-free. A fronteira do lote é a única época de reclamação.
2. **Núcleo comum a A e B.** As estruturas do lote vão para memória nativa com layout fixo de 64 bits: `RenderCommand` de 64 bytes, filas de 256 comandos, jobs, estados compartilhados e `FetchData` no layout do `PipeLayout`. O mesmo vale para a região de arestas (reservada uma vez, nunca realocada), os zero buffers por worker e a imagem de destino. O protocolo de sincronização é o do upstream (`WorkerSynchronization` + flags do worker thread) sobre as primitivas que outro agente está gerando com asmjit e APIs do SO.
3. **Modo A** reaproveita quase todo o código Dart já validado (edge builder, rasterizador, pipeline de referência), rodando em isolates persistentes de um pool global. Os pipelines JIT são chamados por endereço via um trampolim FFI *leaf*. Custos principais:
   - o `Isolate.spawn` é assíncrono, então é preciso um aquecimento explícito do pool;
   - as pausas de GC atingem o grupo inteiro, então o laço dos workers não pode alocar;
   - todo dado compartilhado precisa ser serializado para memória nativa (paths e fontes vivem no heap Dart).
4. **Modo B** move a fase de bandas inteira para código nativo gerado: o laço `process_band`, o `CommandProcAsync::fill_analytic` com o `AnalyticRasterizer` em modo banda, e as chamadas aos `fill_func`. Tudo roda em threads criadas por `pthread_create`/`CreateThread` via FFI. A fase de jobs (paths, stroker, texto) continua em Dart:
   - no produtor;
   - ou em workers do modo A (híbrido A+B, a configuração final recomendada para hosts com JIT).

   Em hosts sem JIT (32 bits, riscv64, iOS) só existe o modo A.
5. **Plano em fases.** O assíncrono com **um único** worker (`thread_count = 1`, que no upstream já é assíncrono sem threads extras) vem primeiro e é validado contra o upstream. Depois vêm o modo A, o rasterizador nativo e o modo B, e por fim as otimizações (lotes em pipeline, `flushAsync`, texto em workers). A validação estende o `tool/upstream_blend2d/context_dump.cpp` para gravar a saída do upstream com `thread_count = 1, 2, 4, 8`.

---

## 1. Objetivos, não-objetivos e vocabulário

**Objetivos**

- **Saída bit a bit igual ao modo assíncrono do upstream** com o mesmo `thread_count`, e igual ao modo síncrono sempre que o upstream também for. A igualdade ST × MT é medida no upstream; não é presumida (§2.8).
- **Determinismo**: a saída não depende do escalonamento, do número de núcleos nem de atrasos. Depende só dos comandos e do `thread_count`, que fixa a altura de banda.
- **Escalabilidade** próxima da linear na fase de bandas, que domina o custo em cenas grandes.
- **API do upstream**: `thread_count`, `BL_CONTEXT_CREATE_FLAG_FALLBACK_TO_SYNC`, `ISOLATED_THREAD_POOL`, `flush(BL_CONTEXT_FLUSH_SYNC)`, propriedade `thread_count`, `BL_CONTEXT_ERROR_FLAG_THREAD_POOL_EXHAUSTED`.
- **SDK mínimo 3.6.2.** Recursos de SDKs novos entram só por detecção (§7.6).

**Não-objetivos (por ora)**

- Web/wasm: sem `dart:ffi` não há memória compartilhada.
- Pipelines de dois estágios (`fetch_func != nullptr`), que o próprio upstream deixa como `// TODO` no modo assíncrono.
- Renderização em camadas.

**Vocabulário**

- *Produtor*: o isolate do usuário, que grava comandos.
- *Worker 0*: o produtor agindo como worker durante o flush, como o `sync_work_data` do upstream.
- *Workers 1..n*: isolates (modo A) ou threads nativas (modo B).
- *Lote* (`RenderBatch`): tudo o que é gravado entre dois flushes.
- *Banda*: faixa de `band_height` linhas da imagem.

---

## 2. A arquitetura assíncrona do upstream

### 2.1 Visão geral

```
 thread do usuário (produtor)                       workers 1..n (pool global)
 ───────────────────────────                        ──────────────────────────
 fill/stroke/blit  ──► RenderCommand (fila de 256) ─┐
                   └─► RenderJob (se geometria     │  lote = ArenaList<RenderCommandQueue>
                       precisa virar arestas)      │       + ArenaList<RenderJobQueue>
 ...                                               │
 flush(SYNC) / lote cheio / end()                  ▼
   finalize_batch; init_batch(w) ; before_start ──► run(worker_thread_entry) em cada worker
   worker 0 = sync_work_data ───────────┐          │
                                        ▼          ▼
                     Fase 1: jobs   (job_index = fetch_add; qualquer worker pega qualquer job)
                     ── barreira jobs_running_count / futex_jobs_finished ──
                     Fase 2: bandas (banda b ↔ worker b mod (n+1); comandos em ordem)
                     ── thread_done / futex_bands_finished ──
   wait_for_threads_to_finish; acumula erros; libera FetchData/máscaras retidas; zera arenas
```

### 2.2 Ativação (`attach`, `WorkerManager::init`)

- **Semântica de `thread_count`** (`context.h`):
  - `0`: síncrono.
  - `1`: assíncrono, mas só a thread do usuário trabalha (`worker_count = thread_count - 1 = 0`).
  - `k > 1`: `k - 1` threads do pool mais a do usuário.
  - O valor é limitado a `BL_RUNTIME_MAX_THREAD_COUNT = 32`; o pool global tem no máximo 64 threads.
  - Com `FALLBACK_TO_SYNC` e `k = 1`, o contexto fica síncrono.
  - Se o pool não entrega nenhuma thread, o erro vira `BL_CONTEXT_ERROR_FLAG_THREAD_POOL_EXHAUSTED`. O contexto continua assíncrono só com a thread do usuário, a menos que `FALLBACK_TO_SYNC` peça modo síncrono.
- **Altura de banda** (`calculate_band_height`):
  - Começa em 64 e é reduzida pela metade até que `w × h_banda × 4 B ≤ 256 KiB` (células cabem no cache), com mínimo de 8.
  - Com `thread_count > 1`, é reduzida mais até que `band_count ≥ thread_count`.
  - Consequência: **a altura de banda depende do `thread_count`**, e por isso o `thread_count` faz parte da chave de validação.
- **Quantização de Y**: `calculate_command_quantization_shift` dá o shift que reduz o `y0` de cada comando a 8 bits (`_quantizedY0[i]`). O valor nunca é menor que a altura de banda, para que o teste "o comando já começou nesta banda?" seja uma comparação de bytes.
- **Memória por worker**:
  - um `WorkData` alinhado a linha de cache;
  - `work_zone` (arena de 64 KiB por bloco);
  - um `zero_buffer` com bits + células de uma banda (`calculate_zeroed_memory_size`);
  - um `EdgeStorage` com uma `EdgeList` por banda (`init_band_data`).
- **Memória do gerenciador**:
  - O `WorkerManager` tem um `ArenaAllocator` de 128 KiB por bloco, onde vivem lote, filas, jobs, `RenderFetchData` (pool pré-alocado de 32) e estados compartilhados (pool de fill + stroke).
  - O contexto troca o `virt` para `raster_impl_virt_async`; os frontends são os mesmos templates `kRM = kAsync`.

### 2.3 Gravação

**`RenderCommand`** (`rendercommand_p.h`):

- Tem 64 bytes em 64 bits; os ponteiros são `Ptr64`, então o layout é o mesmo em 32 bits.
- Campos:
  - `payload[32]`: `FillBox`, `FillBoxMaskA` ou `FillAnalytic {mask_fetch_data, edges, fill_rule, fixed_y0, state_slot_index}`;
  - `alpha`, `type`, `flags`;
  - `source`: cor sólida ou ponteiro para `RenderFetchData`;
  - `DispatchData {fill_func, fetch_func}`, em união com a `Signature` usada durante a construção.
- Tipos: `kFillBoxA`, `kFillBoxU`, `kFillAnalytic`, `kFillBoxMaskA`.

**`RenderCommandQueue`** (`renderqueue_p.h`):

- Até 256 comandos.
- Um `FixedBitArray` com as marcas de `FetchData` a liberar no fim do lote.
- `_quantizedY0[256]` começa em `0xFF` (`kInvalidQuantizedCoordinate`).
- As filas formam uma `ArenaList`, e os comandos são endereçados por (fila, índice).

**Quando um comando vira job** (`renderjob_p.h`, `rastercontext.cpp`):

- **Path com mais de 10 vértices** (`BL_RASTER_CONTEXT_MINIMUM_ASYNC_PATH_SIZE`): cria um `RenderJob_GeometryOp` com o path retido (`bl_object_private_init_weak_tagged`, incremento atômico do refcount). O comando nasce com `edges = nullptr`, `qy0 = 0xFF`.
- **Formas simples** (círculo, elipse, round rect...): job com cópia dos bytes da forma.
- **Stroke**: job de stroke com `SharedFillState` + `SharedBaseStrokeState`/`SharedExtendedStrokeState`, alocados uma vez por mudança de estado num pool (`kSharedStateFill`/`kSharedStateStroke*` em `context_flags`).
- **Texto**: `RenderJob_TextOp`. O texto bruto é copiado até 256 bytes; acima disso vira `BLGlyphBuffer`; glyph runs são copiados para a arena.
- **Paths pequenos, polígonos e caixas**: arestas construídas **na hora**, pela thread do usuário, no `sync_work_data`. `fill_clipped_edges<kAsync>` grava o comando com `edges = flatten_edge_links()`, `fixed_y0` e `qy0` já definidos.

**`FetchData`**:

- O pool de 32 `RenderFetchData` por vez é usado pelos estilos não sólidos.
- Em `enqueue_command`, a primeira vez que uma `FetchData` aparece num lote (`fetch_data->batch_id != batch_id`), ela recebe `retain(1)`. O comando ganha `kRetainsStyleFetchData` e o bit correspondente em `_fetch_data_marks`.
- No fim do lote, `release_batch_fetch_data` percorre as marcas e solta `FetchData` e imagens de máscara.
- O refcount da `FetchData` **não é atômico**: só a thread do usuário mexe nele.
- O estilo (`BLImage`/`BLGradient`) é retido por `finalize_explicit_op<kAsync>`.

**Recursos esgotados**:

- Cada caminho de gravação marca `ContextFlags::kMTFullOrExhausted` quando uma fila enche ou um pool acaba.
- Na próxima chamada, `handle_queues_full_or_pools_exhausted` repõe tudo de uma vez.
- Se o total de comandos passou de `command_queue_limit` (padrão 10240, alinhado a 256), ela faz `flush_render_batch`. **Esse é o único back-pressure do upstream: o flush síncrono.**

### 2.4 Flush (`flush_render_batch`)

1. `finalize_batch()` fecha as filas e preenche os contadores:
   - `worker_count = thread_count + 1`;
   - `job_count`, `command_count`, `state_slot_count`, `band_count`;
   - `batch_id`, que é incrementado e nunca fica 0.
2. Para cada worker: `init_batch(batch)` (store atômico) e `init_context_data(dst, origin)`.
3. `before_start(n, has_jobs)`:
   - `jobs_running_count = has_jobs ? n+1 : 0`;
   - `threads_running_count = n`;
   - `futex_jobs_finished = 0` (store forte).
4. `thread->run(worker_thread_entry, work_data)` acorda cada worker do pool (§2.6).
5. A thread do usuário roda `process_work_data(&sync_work_data, batch)` como worker 0. Ela salva e restaura o clip box do edge builder (`SyncWorkState`).
6. `wait_for_threads_to_finish()`, depois `sync.accumulated_error_flags |= batch->accumulated_error_flags`.
7. `release_batch_fetch_data`, `mgr._allocator.clear()`, `init_first_batch()`, `sync_work_data.start_over()`, e invalidação dos estados compartilhados.

### 2.5 `WorkerProc::process_work_data`

- **Início**: `start_over()`, que limpa a `work_zone` e o `EdgeStorage` do worker, exceto no worker 0, cujas arestas foram gravadas durante a gravação.
  - Isso só é seguro aqui: as arestas produzidas por um job no lote anterior foram lidas por **todos** os workers na fase de bandas daquele lote.
- **Fase 1, `process_jobs`**:
  - Laço `job_index = fetch_add(&batch->_job_index)` até `job_count`, percorrendo a lista de filas de jobs.
  - Cada job roda o edge builder na `WorkData` do worker que o pegou e grava no comando o ponteiro das arestas e o `qy0` (`assign_edges`).
  - Cada comando tem um único job, ou seja, **um único escritor**.
  - Depois vem `wait_for_jobs_to_finish()`: o último a decrementar `jobs_running_count` incrementa `futex_jobs_finished` e faz `wake_all`; os demais esperam.
- **Fase 2, `process_commands`**:
  - Aloca na `work_zone`:
    - os *state slots* (`SlotData {edges, active}` por comando analítico);
    - o bitset `pending` de comandos (1 bit por comando).
  - Percorre **as bandas `worker_id, worker_id + worker_count, ...`** em ordem crescente.
    - A distribuição é estática e intercalada.
    - Um comentário fala em "próxima banda disponível", mas o código é estático.
    - Bandas consecutivas por worker (`consecutive_band_count`) regrediram o `bl_bench` com 4+ threads e estão desligadas.
  - `process_band`:
    - para cada palavra do bitset `pending`, cruza com o *matcher* SIMD `bandQy0 >= _quantizedY0[i]`;
    - executa os comandos ativos **em ordem crescente de índice**;
    - limpa o bit quando o comando termina (`kDone`: o `y1` do comando está nesta banda ou antes).
  - `fill_analytic` assíncrono:
    - Na primeira banda que toca o comando, inicializa o slot.
    - Nas seguintes, retoma `edges` (arestas ainda não ativadas) e `active` (arestas ativas, com o estado do rasterizador salvo).
    - Como as bandas de um worker não são consecutivas, cada aresta é avançada com `advanceToY(bandY0)`, aritmética inteira exata (`acc_err_multi_step`).
    - O resultado vai para o `zero_buffer` do worker. Depois vem `fill_func(ctx_data, fill_data, fetch_data)` com a caixa `[minX, maxX] × banda`; o pipeline lê as células e as zera de volta.
    - As arestas ativas descartadas voltam para um pool local (`_pooled_edges`).
- **`finished`**: `batch->accumulate_error_flags` (`fetch_or` relaxado) e `reset_batch`.

### 2.6 Sincronização e threads

**`WorkerSynchronization`**: três linhas de cache.

- `Header`: `use_futex` e a barreira TSAN.
- `Status`:
  - `jobs_running_count`, `threads_running_count`, `waiting_for_completion`;
  - `futex_jobs_finished` e `futex_bands_finished`, numa segunda metade de linha.
- `PortableData`: mutex + duas condvars, usadas quando não há futex.

**Futex** (`futex_p.h`):

- Linux: `SYS_futex` com `FUTEX_*_PRIVATE`.
- OpenBSD: `futex()`.
- Windows: `WaitOnAddress`/`WakeByAddressSingle`/`WakeByAddressAll`, resolvidos em tempo de execução de `api-ms-win-core-synch-l1-2-0.dll`.
- **macOS não tem**: usa o caminho portável (mutex + condvar).

**Worker thread** (`thread.cpp`, `BLFutexWorkerThread`):

- Uma palavra `flags` por thread, numa linha de cache própria, com os bits `SLEEPING`, `QUITTING`, `ENQUEUING_WORK` e `ENQUEUED_WORK`.
- `run()`:
  1. `fetch_or(ENQUEUING)`; devolve `BL_ERROR_BUSY` se a thread já estiver ocupada ou saindo;
  2. grava `func`/`data` (relaxado);
  3. `fetch_or(ENQUEUED)` seq_cst;
  4. se o valor anterior tinha `SLEEPING`, `wake_one`.
- O laço da thread:
  1. `fetch_and(~SLEEPING)`;
  2. se há trabalho: lê o item, limpa `ENQUEUING|ENQUEUED` e executa;
  3. se outra thread está enfileirando, faz até 32 giros;
  4. senão, `fetch_or(SLEEPING)`, reverifica e chama `Futex::wait(&flags, flags|SLEEPING)`.

Esse é o padrão de "evento com contador" sobre futex (Drepper, §3.6): a syscall só acontece quando alguém de fato dorme.

**Pool** (`threadpool.cpp`):

- `acquire_threads` cria threads sob demanda até `max_thread_count` (64) e reaproveita as ociosas.
- A pilha mínima é sondada (`pthread_attr_setstacksize` com tamanho dobrado até funcionar).
- `release_threads` devolve as threads ao pool, onde ficam dormindo.

### 2.7 Memória e ciclo de vida

| Memória | Dono / escritor | Leitores | Liberada |
|---|---|---|---|
| Arena do `WorkerManager` (lote, filas, jobs, `FetchData`, estados compartilhados, texto) | produtor, na gravação | todos os workers | `clear()` no fim do flush |
| `work_zone` do worker `i` (arestas dos jobs de `i`, slots, `pending`, arestas ativas) | worker `i` | arestas: todos, na fase 2 | `start_over()` no início do próximo lote |
| `work_zone` do worker 0 (arestas gravadas pela thread do usuário) | produtor | todos, na fase 2 | `start_over()` no fim do flush |
| `zero_buffer` do worker `i` | worker `i` (rasterizador escreve, pipeline zera) | worker `i` | com o contexto |
| Linhas da banda `b` do destino | worker `b mod (n+1)` | — | — |
| Paths/estilos/máscaras retidos | refcount; jobs destroem paths no worker (atômico) | — | fim do lote |

Não há estrutura lock-free com nós liberados individualmente. **A fronteira do lote é um ponto quiescente global**: depois de `wait_for_threads_to_finish`, nenhum worker referencia nada do lote. Isso equivale à reclamação baseada em épocas (EBR/QSBR, §3.5) com época = lote.

### 2.8 Por que a saída é determinística, e o que precisa ser medido

**Garantias estruturais:**

- Cada pixel pertence a uma banda, e cada banda é processada inteira por um único worker, comando a comando, **na ordem de gravação**. A sequência de operações de composição aplicadas a cada pixel é a mesma do modo síncrono.
- Cada comando tem exatamente um produtor de arestas: a thread do usuário ou um único job. O edge builder é determinístico, e a barreira entre as fases publica as arestas antes de qualquer leitura.
- A distribuição de bandas é **estática**. Mesmo se fosse dinâmica, a cobertura não mudaria: `advanceToY` é exata, e o estado por comando é privado do worker.
- Os erros são acumulados por OR, que é comutativo.

**Fontes de diferença ST × MT a medir no upstream:**

- **Fills de caixa divididos por banda.** No síncrono, `fill_box_a/u` faz uma chamada para a caixa inteira; no assíncrono, uma por banda. Fetchers com estado incremental por linha em ponto flutuante (radial, cônico) podem ter o estado inicial calculado em `y0` da banda, em vez de acumulado desde o `y0` da caixa. Os gradientes lineares e os patterns usam ponto fixo inteiro e devem ser exatos.
- **Altura de banda.** Depende de `thread_count` (§2.2), então muda os pontos de divisão das chamadas `fill_func` no analítico e nas caixas.
- **Alinhamento.** Um bug conhecido do upstream (SrcCopy analítico em A8 varia com o alinhamento do destino, ver `roteiro_blend2d.md`) pode reagir a divisões diferentes.

O upstream não afirma em lugar nenhum que ST e MT dão saída idêntica. A documentação de multithreading diz apenas que um exemplo dá o mesmo resultado; o "pixel identical" da página *about* compara os pipelines de referência e JIT. **A meta do port é portanto: MT do port = MT do upstream para o mesmo `thread_count`**. Onde o upstream ST ≠ MT, seguimos o MT e documentamos (§9).

### 2.9 TODOs e limitações do próprio upstream

- `fetch_func != nullptr` → `// TODO` nos quatro tipos de comando assíncronos. Os pipelines são sempre de um estágio.
- Cálculo de `FetchData` pendente em jobs (`kComputePendingFetchData`): comentado ("needs more testing").
- `_past_block`, para reaproveitar blocos da arena entre lotes: não usado.
- Bandas consecutivas por worker: desligado.

---

## 3. Estado da arte e o que se aplica

### 3.1 Filas concorrentes

- **Michael & Scott, PODC 1996** ("Simple, Fast, and Practical Non-Blocking and Blocking Concurrent Queue Algorithms", DOI 10.1145/248052.248106).
  - Fila FIFO lock-free sobre lista ligada com nó sentinela e CAS em `head`/`tail`.
  - Variante bloqueante com dois locks.
  - Exige reclamação de nós (contadores ABA ou §3.5).
- **Vyukov, "Bounded MPMC queue"** (1024cores.net, ~2010; o domínio original foi sequestrado, consultar pelo Web Archive).
  - Anel potência de 2, um número de sequência por célula.
  - Produtor: CAS em `enqueue_pos`, grava o dado, publica `seq = pos+1` com release.
  - Consumidor: espera `seq == pos+1` e libera com `seq = pos + capacidade`.
  - Um CAS por operação, nenhuma alocação. Não é lock-free no sentido estrito: uma thread parada entre o CAS e a publicação bloqueia a célula.
- **Morrison & Afek, PPoPP 2013** ("Fast Concurrent Queues for x86 Processors", LCRQ, DOI 10.1145/2442516.2442527).
  - Anéis em que `head`/`tail` avançam por *fetch-and-add*, encadeados para não ter limite.
  - Tese: sob contenção o FAA escala, enquanto laços de CAS colapsam.
- **Yang & Mellor-Crummey, PPoPP 2016** ("A Wait-free Queue as Fast as Fetch-and-Add", DOI 10.1145/2851141.2851168) e **Nikolaev, DISC 2019** (SCQ, DOI 10.4230/LIPIcs.DISC.2019.28): FAA nos pontos quentes, com variantes wait-free/portáveis (CAS de uma palavra).

**Aplica-se?** Só a lição do FAA.

- O padrão do Blend2D não é produtor/consumidor contínuo: é *bulk-synchronous*. O produtor publica um vetor imutável de N jobs, e os workers o consomem com um único contador `fetch_add`, que é o caso degenerado (e ótimo) da LCRQ: um índice num array já cheio, sem CAS nem reclamação.
- Uma fila MPMC limitada (Vyukov) só seria útil no futuro, para lotes em pipeline (§8, Fase 5) — e lá basta um anel SPSC de 2 slots.

### 3.2 Work stealing

- **Blumofe & Leiserson, FOCS 1994 / JACM 46(5) 1999** ("Scheduling Multithreaded Computations by Work Stealing", DOI 10.1145/324133.324234): roubo aleatório com tempo esperado T₁/P + O(T∞). É a base do Cilk.
- **Chase & Lev, SPAA 2005** ("Dynamic Circular Work-Stealing Deque", DOI 10.1145/1073970.1073974): deque circular expansível; o dono não faz CAS no caso comum.
- **Lê, Pop, Cohen & Zappa Nardelli, PPoPP 2013** ("Correct and Efficient Work-Stealing for Weak Memory Models", DOI 10.1145/2442516.2442524): ordenações mínimas em C11, provadas, mapeadas para ARMv7/POWER.

**Aplica-se?** Não, no núcleo.

- O trabalho do lote é conhecido por inteiro antes de começar, sem paralelismo aninhado. Os jobs são distribuídos por FAA, que já é balanceamento dinâmico.
- As bandas têm dono fixo, e a correção do estado por comando (`SlotData`) exige que **cada worker veja suas bandas em ordem crescente**.
- Roubar bandas com um FAA global (todos pegam a "próxima banda" em ordem crescente) preserva essa propriedade e é um experimento barato da Fase 5. Roubar de deques arbitrários não preserva.
- O artigo de Lê et al. continua valendo como **referência de ordenação de memória em ARM64** para nossas primitivas (§5.4).

### 3.3 LMAX Disruptor

**Thompson, Farley, Barker, Gee & Stewart, white paper, maio de 2011** (https://lmax-exchange.github.io/disruptor/disruptor.html).

- Anel pré-alocado e reutilizado, cursores de sequência, barreiras de sequência, estratégias de espera configuráveis (spin/yield/bloqueio).
- *Single-writer principle*: cada dado tem um só escritor.
- *Batching effect*: o consumidor atrasado processa tudo até o cursor de uma vez.
- Atenção a falso compartilhamento.

**Aplica-se?** Sim, como princípios, que o upstream já segue:

- lote = efeito de lote;
- arenas reutilizadas sem alocação no caminho quente;
- cada campo com um único escritor: `jobs_running_count` é a exceção (RMW), e o status de cada worker fica em linha própria;
- spin curto antes de dormir.

Para a Fase 5, dois lotes em voo formam literalmente um Disruptor de 2 slots: o produtor escreve o lote N+1 enquanto os workers consomem o N, com uma sequência de lote como barreira.

### 3.4 Atores e seus runtimes

- **Hewitt, Bishop & Steiger, IJCAI 1973** ("A Universal Modular ACTOR Formalism for Artificial Intelligence", pp. 235–244): computação por atores que trocam mensagens assíncronas, sem estado compartilhado. Os isolates Dart são atores.
- **Erlang/BEAM**:
  - Armstrong, tese, KTH 2003 ("Making reliable distributed systems in the presence of software errors").
  - Desde o R13: um scheduler por núcleo com run queue própria, balanceamento periódico e roubo quando ocioso. A documentação do ERTS ("Process Management Optimizations") registra que uma run queue lock-free testada foi **mais lenta** que a versão com lock.
  - Lundin, EUC 2008, "Inside the Erlang VM with focus on SMP".
- **Akka** (documentação de dispatchers/mailboxes, doc.akka.io): o parâmetro `throughput` (mensagens por ator antes de trocar de thread) explicita a troca entre lote e justiça; trabalho bloqueante vai para dispatcher dedicado.
- **Pony**:
  - **Clebsch, Drossopoulou, Blessing & McNeil, AGERE! 2015** ("Deny Capabilities for Safe, Fast Actors", DOI 10.1145/2824815.2824816): `iso`, `val`, `ref`, `trn`, `box` e `tag` dizem o que é negado a outros aliases; permitem passar mensagens sem cópia e sem corrida.
  - **Clebsch et al., OOPSLA 2017** ("Orca: GC and Type System Co-Design for Actor Languages", PACMPL 1, art. 72, DOI 10.1145/3133896): GC por ator sem stop-the-world, viabilizado pelas capacidades.

**Aplica-se?**

1. **O modelo de capacidades é a melhor forma de descrever as regras de posse do nosso design**, verificadas por fase em vez de por tipo:
   - na gravação o lote é `iso` do produtor;
   - publicado, vira `val` (imutável, compartilhado);
   - a região de arestas do worker `i` é `iso` de `i` na fase 1 e `val` na fase 2;
   - as linhas de uma banda são `iso` do dono da banda.

   As barreiras são os pontos de transferência de capacidade (§5.6).
2. **Isolates são atores**: o envio de mensagens Dart serve só para controle (spawn, encerramento, erros), não para o caminho quente.
3. **A lição do BEAM e do Akka**: workers persistentes por núcleo, poucos e ociosos dormindo, e nada de fila central lock-free "por esporte".
4. **O ORCA mostra o custo de um GC compartilhado**: no grupo de isolates Dart o heap é do grupo, e uma coleta pausa todos os isolates do grupo, inclusive workers (§6.5). O modo B escapa disso por construção.

### 3.5 Reclamação de memória

- **Michael, IEEE TPDS 15(6) 2004** ("Hazard Pointers: Safe Memory Reclamation for Lock-Free Objects", DOI 10.1109/TPDS.2004.8).
- **Fraser, "Practical lock-freedom"**, tese, Cambridge, UCAM-CL-TR-579, 2004: reclamação baseada em épocas (EBR).
- **Hart, McKenney, Demke Brown & Walpole, JPDC 67(12) 2007** ("Performance of memory reclamation for lockless synchronization", DOI 10.1016/j.jpdc.2007.04.010): QSBR/EBR são baratos, mas uma thread parada impede a liberação; HP limita a memória pendente ao custo de barreiras.

**Aplica-se?** Como enquadramento: o fim do flush é um estado quiescente global, então usamos **"EBR com época = lote" sem nenhum custo por acesso**. A ressalva de Hart et al. vira uma regra: **um worker travado trava o flush**. Por isso o tratamento de erros (§5.9) garante que todo worker sempre chegue às barreiras. Hazard pointers são desnecessários.

### 3.6 Futex e espera/despertar por endereço

- **Franke, Russell & Kirkwood, OLS 2002** ("Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux", pp. 479–495): caminho sem disputa em espaço de usuário; o kernel só entra para dormir ou acordar, numa fila indexada pelo endereço.
- **Drepper, "Futexes Are Tricky"** (Red Hat, rev. 1.4, 2008, https://www.akkadia.org/drepper/futex.pdf):
  - as versões ingênuas são incorretas ou fazem wakes demais;
  - a solução para mutex é o protocolo de 3 estados (0 livre, 1 travado, 2 travado com espera);
  - sempre reverificar o valor depois de acordar.
- **APIs**:
  - Linux `futex(2)` (`FUTEX_WAIT/WAKE_PRIVATE`; `futex_waitv(2)` desde 5.16).
  - Windows `WaitOnAddress`/`WakeByAddress{Single,All}` (Windows 8+, `api-ms-win-core-synch-l1-2-0.dll`; só intraprocesso; acordar espúrio exige laço).
  - macOS/iOS `os_sync_wait_on_address`/`os_sync_wake_by_address_{any,all}` (macOS 14.4 / iOS 17.4, 4 ou 8 bytes, com timeout). A Apple recomenda essa API só para primitivas sem dono (eventos, condvars, semáforos), que é exatamente o nosso caso.
  - Antes do macOS 14.4: `__ulock_wait`/`__ulock_wake`, privado; o libc++ o usa em `std::atomic::wait`. Evitar em builds de App Store.
  - Último recurso: `pthread_mutex` + `pthread_cond` via FFI.

**Aplica-se?** Diretamente. Só precisamos de **eventos e contadores** (não de mutex com dono), que são o caso fácil:

- `wait(addr, expected)` só dorme se `*addr == expected`;
- `wake_one`/`wake_all`;
- **sempre em laço com reverificação**.

O protocolo do upstream (§2.6) é a referência. A contribuição de Drepper aqui é a disciplina de só chamar o kernel quando há dormentes (bit `SLEEPING`).

### 3.7 Rasterização paralela

- **Molnar, Cox, Ellsworth & Fuchs, IEEE CG&A 14(4) 1994** ("A Sorting Classification of Parallel Rendering", DOI 10.1109/38.291528): sort-first / sort-middle / sort-last. O Blend2D MT é **sort-middle por bandas**:
  - a geometria é processada uma vez, em qualquer worker (fase 1);
  - a cobertura e a composição são particionadas no espaço da tela (fase 2);
  - a ordem da API é preservada dentro de cada banda.
- **Laine & Karras, HPG 2011** ("High-Performance Software Rasterization on GPUs", DOI 10.1145/2018323.2018337): binning em bins e depois tiles, filas por bin, preservação da ordem da API. Mostra que um rasterizador em software, bem particionado, mantém a ordem com custo baixo.
- **Seiler et al., SIGGRAPH 2008 / ACM TOG 27(3)** ("Larrabee: A Many-Core x86 Architecture for Visual Computing", DOI 10.1145/1360612.1360617): pipeline de renderização em software sobre muitos núcleos x86 com binning em tiles.
- **Li, Hou & Zhou, SIGGRAPH Asia 2016 / ACM TOG 35(6)** ("Efficient GPU Path Rendering Using Scanline Rasterization", DOI 10.1145/2980179.2982434): rasterização por scanline de paths, eficiente em trabalho.
- **Levien, "A sort-middle architecture for 2D graphics"** (blog, 12/06/2020) e o Vello (sucessor do piet-gpu, com variantes CPU):
  - binning de elementos;
  - rasterização grossa com listas de comandos por tile e *backdrop* (número de enrolamento acumulado);
  - rasterização fina por tile.
- **Blend2D, "Multithreaded Rendering"** (https://blend2d.com/doc/multithreaded-rendering.html) e página de desempenho:
  - o contexto "serializa as operações, que são completadas depois em lotes";
  - cada worker processa bandas inteiras, sem sincronização entre workers;
  - 2–4 threads bastam para a maioria das cargas;
  - pool esgotado → o contexto continua assíncrono só na thread do usuário;
  - flush SYNC e `end()` são caros;
  - recurso marcado como experimental;
  - entrou no beta13 (abril de 2020) e o despacho foi reescrito em 2023;
  - ganho de ~3,8× com 4 threads em 256×256, mas perda em 8×8.

**Aplica-se?** A escolha upstream de **bandas horizontais em vez de tiles 2D** é natural para um rasterizador de scanline com células acumuladas por linha. O "backdrop" do Vello é exatamente o que as arestas ativas por banda (`SlotData.active`) carregam entre bandas. Não há razão para trocar o particionamento: o port precisa ser bit a bit igual, e o upstream já é sort-middle. O que importa da literatura:

1. preservar a ordem da API por região (já garantido);
2. evitar sincronização na fase fina (bandas com dono fixo);
3. o custo fixo por lote domina formas pequenas, daí o limiar de 10 vértices e a recomendação "medir antes" da documentação.

### 3.8 Modelos de memória

- **Boehm & Adve, PLDI 2008** ("Foundations of the C++ Concurrency Memory Model", DOI 10.1145/1375581.1375591): programas sem corrida de dados se comportam como sequencialmente consistentes; atomics relaxados são a válvula de escape.
- **Herlihy, Shavit, Luchangco & Spear, *The Art of Multiprocessor Programming*, 2ª ed., Morgan Kaufmann 2020**: referência geral.

**Aplica-se?** O Dart não tem modelo de memória para memória nativa compartilhada (a proposta do §3.9 propõe "DRF-SC" como JS/Go). Por isso **toda sincronização é feita em código nativo**: stubs asmjit com `ldar`/`stlr` em A64, `lock xadd`/`xchg` em x86. As leituras e escritas Dart comuns só tocam dados que, pelas regras de posse (§5.6), não estão em corrida.

### 3.9 Concorrência em Dart

- **Isolates** (dart.dev, "Concurrency in Dart"): heap próprio por isolate do ponto de vista da linguagem, uma thread de execução e um event loop por isolate; comunicação por mensagens.
- **Isolate groups** (Dart 2.15, dez/2021, anúncio "Announcing Dart 2.15"):
  - `Isolate.spawn` cria o isolate no mesmo grupo, com heap e código compartilhados internamente.
  - Ganhos anunciados: ~100× na latência de criação, 10–100× menos memória base por isolate, ~8× na comunicação.
  - `Isolate.exit` (API desde 2.12) passa o resultado sem cópia.
- **`TransferableTypedData`** (2.4): transfere bytes entre isolates em tempo constante após um `fromList` O(n).
- **`NativeCallable.listener`** (3.1): ponteiro de função C chamável **de qualquer thread**; a chamada vira mensagem assíncrona no event loop do isolate dono. Só aceita funções `void`.
- **`NativeCallable.isolateLocal`** (3.2): síncrono, só na thread do isolate dono.
- **`NativeCallable.isolateGroupBound`**:
  - experimental; chamável de qualquer thread e roda "no grupo" sem isolate corrente;
  - acessar estado não compartilhado lança erro;
  - segundo o CHANGELOG da 3.14, passou a exigir `--experimental-shared-data` (SDK issue #64285).
- **Proposta "Shared memory multithreading"** (dart-lang/language, `working/333 - shared memory multithreading/proposal.md`; commits de Slava Egorov, 2024–2026):
  - campos estáticos compartilhados (`@pragma('vm:shared')`);
  - `Isolate.runShared`;
  - `NativeCallable.shared`;
  - `dart:concurrent` com `Thread`, `ThreadPool`, `AtomicInt32/64`, `AtomicRef`, `Lock`, `Condition`;
  - extensões atômicas em `Pointer` (`Int32PointerAtomics`, `IntPtrPointerAtomics`: `atomicLoad/Store`, `compareAndSwap`, `fetchAdd/Sub/And/Or/Xor`);
  - modelo DRF-SC.
- **O que existe de fato (verificado com o Dart 3.13.5 stable)**:
  - `dart:concurrent` está no SDK (`Mutex`, `ConditionVariable`), mas a VM aborta sem `--experimental-shared-data`. Com a flag, aborta dizendo que só está disponível em dev/main.
  - `dart:ffi` **não** tem atomics em `Pointer`.

**Consequências para o design**:

1. Atomics e wait/wake vêm de código nativo via FFI (stubs asmjit), atrás de uma interface que poderá ser trocada pelas extensões de `Pointer` quando estabilizarem.
2. Dados compartilhados precisam estar em memória nativa: `Pointer.asTypedList` dá *views* em cada isolate sobre os mesmos bytes, e o código Dart que opera em `Int32List`/`Uint32List`/`Uint8List` funciona sem mudar.
3. Threads nativas não executam Dart no SDK mínimo. Só `NativeCallable.listener` permite que elas *notifiquem* um isolate.
4. Chamadas FFI que bloqueiam (espera em futex) devem ser **não-leaf**: uma chamada leaf mantém a thread em estado de código gerado e impede safepoints, ou seja, GC do grupo. Atomics curtos e os `fill_func` podem ser leaf.

---

## 4. Restrições do port atual que o design precisa resolver

| Item | Hoje no port | Necessário para MT |
|---|---|---|
| Pixels de `BLImage` | `Uint8List` no heap Dart; `JitPipelineCall` copia linhas para memória nativa e de volta a cada chamada | **memória nativa** (`calloc` alinhado a 64 + `asTypedList(finalizer:)`); é o item (1) do roteiro e pré-requisito dos dois modos |
| Arestas | `EdgeArena` com `Int32List mem` crescente; ponteiros são índices de palavra; o layout de 64 bits é emulado | `mem` como *view* de uma **região nativa reservada que nunca se move**; índices globais válidos em todos os isolates e no código nativo (`base + 4·i`) |
| Células/bits (`zero_buffer`) | `Uint32List`/`Uint64List` Dart; bits LSB-first; `JitPipelineCall` inverte para MSB fora do x86 | buffers nativos por worker; rasterizador parametrizado pela ordem de bits privada (`BitOrder::kPrivate`, MSB fora do x86) para o JIT ler sem cópia |
| `FetchData`, `ContextData`, `FillData` | objetos Dart; marshalling no layout `PipeLayout` por chamada | `FetchData` gravada **uma vez** no layout nativo `PipeLayout`, na arena do lote; `ContextData` nativo por worker; `FillData` em scratch nativo por worker |
| `BLPath`, estados de stroke | `Float64List`/`Uint8List` no heap do produtor; refcount em `int` Dart | jobs carregam **cópia serializada** da geometria na arena do lote (o upstream retém; desvio sem efeito na saída) |
| Fontes (`BLFont`/`BLFontFace`) | objetos Dart | texto fica no produtor nas primeiras fases; depois, cache de faces por isolate sobre `BLFontData` em memória nativa |
| Pipelines de referência | closures Dart resolvidas pela `Signature` | workers do modo A resolvem a `Signature` no seu próprio `PipeStaticRuntime`; o comando carrega a `Signature` |
| Pipelines JIT | `JitFunction` + `Expando` de `asFunction` | o comando guarda o **endereço**; os workers chamam via trampolim FFI único |

---

## 5. Design comum (núcleo compartilhado por A e B)

### 5.1 Princípios

1. **Fidelidade estrutural.** Mesmos tipos, nomes, contadores, limites (256 por fila, 10240 por lote, 10 vértices, `band_height`, quantização) e a mesma ordem de operações do upstream. Os desvios só valem quando não mudam a saída e ficam documentados: cópia de geometria em vez de retenção, região de arestas reservada.
2. **Memória nativa para tudo que cruza threads.** Memória Dart só para dados privados de um worker do modo A (slots, bitset `pending`, pool de arestas ativas).
3. **Um escritor por dado em cada fase.** As barreiras são os únicos pontos de troca de dono.
4. **Sincronização só em stubs nativos.** O Dart nunca faz spin em leitura comum de memória nativa: o otimizador pode içar a leitura para fora do laço.

### 5.2 Layout nativo (`raster/mt/mtlayout.dart`)

Um único arquivo de layout com offsets e tamanhos de 64 bits, no estilo do `PipeLayout`. Ele é usado pelos acessores Dart (`ByteData`/views sobre `Pointer`) e pelo gerador asmjit do modo B. Os ponteiros ocupam sempre 8 bytes (`Ptr64`), inclusive em hosts de 32 bits.

```
RenderCommand (64 B, idêntico ao upstream):
  +0   payload[32]        FillBox | FillBoxMaskA | FillAnalytic{mask_fd:8, edges:8, fill_rule:4, fixed_y0:4, slot:4}
  +32  alpha:u32  +36 type:u8  +37 flags:u8  +38 reserved:u16
  +40  source:8           (Solid prgb64 | RenderFetchData*)
  +48  fill_func:8  +56 fetch_func:8                    (DispatchData)
RenderCommandQueue:
  next:8, size:8, fetch_data_marks[256/64]:8×4, quantizedY0[256]:u8,
  signature[256]:u32   ← adição do port (o upstream une Signature e DispatchData);
                          workers de referência precisam dela
  commands[256]:RenderCommand (alinhado a 64)
RenderJobQueue: next:8, size:8, jobs[256]:Ptr64
RenderJob (cabeçalho do upstream) + payload serializado:
  job_type, job_flags, payload_type, meta/final_transform_fixed_type, command_index:u16,
  origin_fixed:2×f64, command_queue:8, shared_fill_state:8, shared_stroke_state:8,
  geometria: forma simples = bytes copiados (como upstream);
             path = {size:8, cmd_ptr:8, vtx_ptr:8} apontando para cópias na arena do lote
RenderBatch (alinhado a 64):
  linha 0: job_index:u64 (FAA), accumulated_error_flags:u32
  linha 1: job_list.first/last, command_list.first/last, worker_count, job_count,
           command_count, band_count, state_slot_count, batch_id
Shared{Fill,BaseStroke,ExtendedStroke}State: os mesmos campos do upstream em f64/u32;
  dash array copiado para a arena do lote
RenderFetchData nativa: cabeçalho do produtor + FetchData no layout PipeLayout
  (gradiente: ponteiro para LUT nativa; pattern: ponteiro para pixels nativos)
```

Os offsets das structs portadas são conferidos contra `offsetof` de um programa C++ pequeno ligado ao upstream, como já é feito no `pipelayout.dart`. Assim, divergências de layout aparecem em teste, não em produção.

### 5.3 Regiões de memória

| Região | Alocação | Dono por fase | Observações |
|---|---|---|---|
| **Arena do lote** (`WorkerManager._allocator`) | blocos nativos de 128 KiB (`malloc`), encadeados; ponteiros absolutos | produtor (gravação) → todos leem (flush) | `clear()` no fim do flush, mantendo o primeiro bloco |
| **Região de arestas** | reservada uma vez por contexto: `mmap(PROT_NONE)`/`VirtualAlloc(MEM_RESERVE)`, dividida em fatias por worker (fatia 0 = produtor); commit sob demanda | fatia `i`: worker `i` escreve na fase 1 (o produtor na gravação, para a fatia 0); todos leem na fase 2 | `EdgeArena.mem` vira *view* `Int32List` da região inteira; os índices são globais. Reserva padrão: 256 MiB por fatia em 64 bits, 8–16 MiB em 32 bits. Os blocos lógicos do `EdgeArena` (64 KiB, mesmos pontos de corte do upstream) não mudam |
| **Zero buffer** | `calloc` alinhado a 64, `calculate_zeroed_memory_size`, um por worker | worker `i` | o rasterizador escreve e o pipeline zera |
| **Scratch do worker** | modo A: listas Dart privadas; modo B: nativo | worker `i` | slots, `pending`, arestas ativas, `FillData`, `ContextData` |
| **Destino** | pixels nativos da `BLImage` | banda `b` → worker `b mod (n+1)` | o `writer_count` da imagem é incrementado no `attach`, como no upstream |
| **Controle** | `WorkerSync` + `WorkerSlot[n+1]`, cada um em linha de cache própria | ver §5.5 | vive enquanto o pool/contexto viver |

**Commit sob demanda.** Linux e macOS usam `mmap` anônimo com `MAP_NORESERVE` e páginas zeradas, sem commit explícito. No Windows, `VirtualAlloc(MEM_COMMIT)` incremental quando o `EdgeArena` cruza o limite comprometido; a checagem é barata, feita no `_newBlock`.

**Esgotamento da fatia.** Vira `BL_ERROR_OUT_OF_MEMORY` no job, que o upstream já trata: o comando é descartado e entra a flag de erro. Na gravação, o produtor força um flush quando a fatia 0 passa de 75%.

### 5.4 Primitivas (contrato com o agente que gera atomics/futex)

**Interface Dart** (`threading/`, nomes do upstream quando existirem):

```dart
abstract final class BLAtomic {          // stubs asmjit, chamados com isLeaf: true
  static int load32Acquire(int addr);    // ldar w / mov (x86 TSO)
  static void store32Release(int addr, int v);
  static int fetchAdd32(int addr, int v);   // acq_rel; também 64 bits (job_index)
  static int fetchOr32(int addr, int v);    // seq_cst (flags do worker, como upstream)
  static int fetchAnd32(int addr, int v);
  static int compareExchange32(int addr, int expected, int desired);
  static void fullFence();               // dmb ish / mfence
  static void instructionSync();         // isb (A64); no-op em x86
  static void spinPause();               // yield / pause
}
abstract final class BLFutex {           // isLeaf: false (pode bloquear)
  static bool get isNative;              // false → caminho portável (mutex+condvar)
  static int wait(int addr, int expected, [int timeoutMs = -1]);
  static void wakeOne(int addr);
  static void wakeAll(int addr);
}
```

**Backends**:

- Linux/Android: syscall `futex` direta (`svc #0` / `syscall`) com `FUTEX_PRIVATE_FLAG`.
- Windows: `WaitOnAddress` / `WakeByAddress*`, resolvidos de `api-ms-win-core-synch-l1-2-0.dll` (fallback: `SRWLOCK` + `CONDITION_VARIABLE`).
- macOS/iOS ≥ 14.4/17.4: `os_sync_wait_on_address(_with_timeout)` / `os_sync_wake_by_address_{any,all}`.
- macOS anterior: `__ulock_wait`/`__ulock_wake` (opcional, desligável) e depois `pthread_mutex`/`pthread_cond`.

O caminho portável reproduz o `PortableData` do upstream. Os objetos `pthread_*_t` ficam em memória nativa com tamanho folgado: 64 B para mutex e 64 B para cond.

**Requisitos**:

- (a) **Timeouts** em `wait`: §6.6 precisa deles para encerramento e diagnóstico.
- (b) **Funções reentrantes e sem estado global Dart**: o modo B chama as mesmas rotinas de threads nativas, ou as inline no código gerado.
- (c) **Expor os endereços das rotinas nativas** (não só os wrappers Dart), para que o código gerado do modo B possa chamá-las.
- (d) **Testes litmus** (MP, SB, contador com N threads, ping-pong de wait/wake) em todos os hosts do CI, inclusive QEMU.

### 5.5 Protocolo de sincronização

É o do upstream (§2.6), com o par `func/data` do `BLThread` substituído por um `WorkerSlot` com o ponteiro do lote. Em pseudo-código (todas as operações atômicas são stubs da §5.4):

```text
WorkerSlot[i] (linha própria): flags:u32 {SLEEPING|QUITTING|ENQUEUING|ENQUEUED}, batch:u64,
                               error_flags:u32, stats...
WorkerSync (3 linhas, como upstream): jobs_running, threads_running, waiting_for_completion |
                                      futex_jobs_finished, futex_bands_finished | portable(mutex, 2 conds)

Produtor.flush():
  finalize_batch()                                   // contadores no RenderBatch
  for i in 1..n: slot[i].batch = batch (relaxed); init_context_data(i)
  before_start(n, job_count > 0)                     // stores + store forte em futex_jobs_finished
  for i in 1..n: run(i)                              // fetch_or ENQUEUING; fetch_or ENQUEUED (seq_cst);
                                                     // se prev & SLEEPING → futex wake_one(&slot[i].flags)
  process_work_data(worker 0, batch)                 // Dart (A) ou nativo via FFI não-leaf (B)
  if n > 0: wait_for_threads_to_finish()             // futex_bands_finished
  errors |= batch.accumulated_error_flags
  release_batch_fetch_data(); arena.clear(); init_first_batch(); fatia 0 start_over()

Worker i (laço persistente):
  loop:
    f = fetch_and(&slot.flags, ~SLEEPING)
    if f & ENQUEUED:
      batch = load_acquire(&slot.batch); fetch_and(&slot.flags, ~(ENQUEUING|ENQUEUED))
      instructionSync()                              // A64: código JIT novo publicado (§7.2)
      thread_started(); process_work_data(i, batch); thread_done(); continue
    if f & QUITTING: break
    if f & ENQUEUING and ++spin < 32: spinPause(); continue
    f = fetch_or(&slot.flags, SLEEPING); if f & (ENQUEUED|QUITTING): continue
    futex_wait(&slot.flags, f|SLEEPING, timeout)     // timeout só no modo A (§6.6)
```

`wait_for_jobs_to_finish`, `thread_done` e `wait_for_threads_to_finish` são os do upstream. O caminho futex e o portável são escolhidos por `BLFutex.isNative`, como `use_futex`.

### 5.6 Posse e ciclo de vida (capacidades por fase)

| Fase | Lote (arena) | Comando `k` | Fatia de arestas `i` | Zero buffer `i` | Linhas da banda `b` | Refcounts Dart |
|---|---|---|---|---|---|---|
| Gravação | `iso` produtor | produtor | fatia 0: produtor; outras: livres | — | produtor só no modo síncrono | produtor |
| Fase 1 (jobs) | `val` | `edges`/`fixed_y0`/`qy0` do comando de um job: `iso` de quem pegou o job | `iso` do worker `i` | — | — | produtor (parado) |
| Barreira jobs | release/acquire em `futex_jobs_finished` / RMW em `jobs_running` | | `iso` → `val` | | | |
| Fase 2 (bandas) | `val` | `val` | `val` | `iso` do worker `i` | `iso` do worker `b mod (n+1)` | produtor (parado) |
| Barreira fim | `thread_done` (RMW) + `futex_bands_finished` | | | | | |
| Pós-flush | produtor libera `FetchData`/máscaras, `clear()` | | fatia 0: `start_over`; outras: `start_over` no início do próximo lote (como upstream) | | | produtor |

**Regras derivadas**:

1. Nenhum worker toca refcounts (não há atomics em objetos Dart). Por isso os jobs carregam cópias e o produtor retém estilos e máscaras até o fim do flush.
2. O produtor **não muda o estado do contexto** durante o flush. Com o flush síncrono isso é trivial (o produtor está dentro do flush); na Fase 5 (lotes em pipeline) vira um invariante verificado.
3. Imagens usadas como pattern ou máscara são retidas pelo lote. Uma escrita do usuário nessas imagens durante um lote aberto passa pelo copy-on-write do `BLImage` (refcount > 1), como no upstream.

### 5.7 Determinismo: invariantes verificáveis

- **D1, ordem por banda.** Dentro de uma banda, os comandos executam em ordem crescente de (fila, índice). Implementação: o bitset `pending` e o laço do `process_band` portados sem mudança.
- **D2, dono único.** A banda `b` é processada só pelo worker `b mod (n+1)`, em ordem crescente de `b`. Em debug, cada worker grava `owner[b]` e `seq[b]`, e o produtor confere no fim do flush.
- **D3, arestas independentes do worker.** O edge builder não lê nada do worker além do clip e da tolerância do `SharedFillState`. Os blocos lógicos do `EdgeArena` têm os mesmos tamanhos em todas as fatias.
- **D4, pipelines puros.** `fill_func` depende só de (`ContextData`, `FillData`, `FetchData`) e da posição absoluta (dither, coordenadas de fetch).
- **D5, independência de `n` efetivo.** A altura de banda é calculada a partir do `thread_count` pedido (`calculate_band_height` usa `options->thread_count`), **não** do número de workers obtidos do pool. Assim, pool esgotado não muda a saída. Isso é fato do upstream e vale preservar.
- **Teste de caos.** Atrasos aleatórios (spins de 0–50 µs) antes de cada barreira, de cada job e de cada banda, ligados por variável de ambiente. A mesma cena roda 100× e precisa dar o mesmo hash.

### 5.8 Back-pressure

- **Como o upstream**:
  - `command_queue_limit` (padrão 10240) dispara flush síncrono;
  - `saved_state_limit` também;
  - pools e filas esgotados disparam reposição (`kMTFullOrExhausted`).
- **Extras do port**:
  - a fatia 0 de arestas passando de 75% força flush;
  - a arena do lote passando de um teto configurável (padrão 64 MiB; 8 MiB em 32 bits) força flush.

  Os dois só mudam *quando* o flush acontece, e o lote é uma fronteira de ordem sem efeito nos pixels. Logo, não afetam a saída.
- **Fase 5 (lotes em pipeline)**: dois slots de lote. O produtor só bloqueia quando ambos estão em voo, como uma barreira de sequência do Disruptor.

### 5.9 Erros

- **Erros de renderização** (OOM em arena/fatia, geometria inválida): `WorkData.accumulate_error` → `batch.accumulate_error_flags`, como no upstream. O comando é descartado; os demais seguem.
- **Exceções Dart em workers do modo A** (bugs): o laço de lote fica em `try { … } finally { barreiras }`. Se a exceção acontece na fase 1, o worker ainda executa `wait_for_jobs_to_finish`; se acontece na fase 2, ainda executa `thread_done`. Em ambos os casos marca `BL_CONTEXT_ERROR_FLAG_UNKNOWN_ERROR` e guarda a mensagem em um buffer nativo do slot, que o produtor converte em log de debug. **Nunca deixar uma barreira sem a contribuição de um worker**: é a ressalva de Hart et al. sobre QSBR.
- **Falhas nativas** (SIGSEGV em código JIT) derrubam o processo nos dois modos, como no upstream.
- **Watchdog de debug**: o produtor espera com timeout (ex.: 10 s). Ao estourar, despeja o estado de `WorkerSync`/`WorkerSlot` e falha o teste em vez de travar o CI.

### 5.10 Integração com o `BLContext`

- `BLContextCreateInfo.threadCount` com a semântica do upstream (§2.2). As flags `kFallbackToSync` e `kIsolatedThreadPool` já existem no port.
- Campo **do port**, sem colidir com as flags do upstream: `BLContextCreateInfo.threadingBackend` = `auto | isolates | nativeThreads`. O `auto` escolhe:
  - `nativeThreads` (Fase 4 em diante) se o JIT está disponível e o modo B suporta o formato e os pipelines;
  - senão, `isolates`;
  - senão (sem pool aquecido e sem B), assíncrono só na thread do usuário, como o upstream com pool esgotado.
- `raster/rastercontext.dart`:
  - ganha `_RasterContextVirtAsync` e os ramos `kRM == kAsync` dos templates, portados como funções separadas ou com um parâmetro de modo, como já se faz para `kSync`;
  - `ensureWorkerMgr()` e `WorkerManager.init(ctxImpl, createInfo)` com as mesmas etapas de `attach`.
- `flush(kSync)`, `end()` e a propriedade `thread_count` (`workers + 1`, ou 0 quando síncrono) como no upstream.
- **Pool global**: `BLThreadPool.global`, com `maxThreadCount = 64` como o upstream. Há uma implementação por backend, isolates ou threads nativas, atrás da mesma interface `acquireThreads(n) → List<WorkerHandle>` / `releaseThreads`.

---

## 6. Modo A — isolates com memória nativa compartilhada

### 6.1 Pool de isolates e custo de partida

- **`Isolate.spawn` é assíncrono** (devolve `Future`), mas `BLContext.begin()` é síncrono, e o event loop do produtor precisa rodar para o isolate nascer. Portanto:
  1. **API de aquecimento**, adição do port: `await BLRuntime.warmUpThreads(n)` (ou `BLThreadPool.global.warmUp(n)`) cria `n` isolates persistentes e espera o "pronto" de cada um. Os isolates ficam dormindo no futex do `WorkerSlot`.
  2. `acquireThreads(n)` entrega os isolates **já prontos**. Se faltar, dispara o spawn em segundo plano para futuros contextos e retorna os disponíveis. Com 0, vale o comportamento do upstream: `THREAD_POOL_EXHAUSTED` e assíncrono só com a thread do usuário, ou síncrono com `FALLBACK_TO_SYNC`. Pela invariante D5, a saída não muda.
- **Handshake de criação**:
  - `Isolate.spawn(_workerMain, WorkerBoot(slotAddr, syncAddr, poolEpoch, sendPort))`, só com inteiros.
  - O worker inicializa estáticos (tabelas, runtime de referência) e cria as views das regiões quando o primeiro lote chega: os endereços de região vêm no `RenderBatch`/contexto, não no boot, porque o worker serve a vários contextos ao longo da vida.
  - Responde "pronto" pela porta e **fecha a `ReceivePort`**, para não manter o processo vivo.
- **Custo a medir na Fase 0**:
  - latência de `Isolate.spawn` no mesmo grupo (AOT e JIT);
  - RSS por isolate;
  - tempo do primeiro lote, que inclui a inicialização lazy de estáticos em cada isolate: cada isolate tem seus próprios estáticos, então tabelas grandes são recriadas por isolate e precisam ser contabilizadas.

  Isolates por flush estão descartados: um spawn custa de dezenas a centenas de µs (valor a medir na Fase 0), o que arruinaria lotes pequenos. Pelo mesmo motivo descartamos `Isolate.run` / `Isolate.exit` por lote.

### 6.2 Laço do worker

```dart
@pragma('vm:entry-point')
void _workerMain(WorkerBoot boot) {
  final slot = WorkerSlotView(boot.slotAddr);  // views nativas; nenhuma alocação no laço
  final ws = WorkerState(boot);                // WorkData do worker: EdgeArena (view da fatia),
                                               // rasterizador, scratch Dart privado
  boot.ready.send(true);
  for (;;) {
    final f = BLAtomic.fetchAnd32(slot.flags, ~kSleeping);
    if (f & kEnqueued != 0) { _runBatch(ws, slot); continue; }   // try/finally com as barreiras
    if (f & kQuitting != 0) break;
    ...spin / SLEEPING / BLFutex.wait(slot.flags, f | kSleeping, _idleTimeoutMs)...
  }
}
```

`_runBatch` é o `WorkerProc::process_work_data` portado. É o mesmo código Dart que o produtor roda como worker 0, mudando só a `WorkData`.

### 6.3 Pipelines nos workers

- **JIT** (x86-64/AArch64): o comando traz `fill_func` (endereço).
  - O worker chama um **trampolim gerado uma vez** pelo asmjit, `void call_fill(fn, ctx, fill, fetch)`, ligado com `asFunction(isLeaf: true)`. Isso evita um `asFunction` por pipeline e por isolate, e o custo do `Expando`.
  - `ContextData` e `FillData` ficam em scratch nativo do worker; a `FetchData` aponta para a arena do lote.
  - O `JitPipelineCall` (cópia por chamada) deixa de ser usado no caminho MT, e no ST também, depois da Fase 0.
- **Referência** (sem JIT: ia32, arm32, riscv64, ou `kDisableJit`):
  - o worker resolve `signature[k]` no seu `PipeStaticRuntime` (cache por isolate);
  - decodifica a `FetchData` nativa para o objeto Dart do fetcher, com cache por endereço e `batch_id`, invalidado a cada lote;
  - LUTs de gradiente e pixels de pattern são *views* nativas.

  Com isso, a `FetchData` do layout `PipeLayout` vira o formato canônico também para o pipeline de referência, e falta escrever o decodificador correspondente, validado por ida e volta.

### 6.4 Jobs nos isolates

- **Geometria**: o job traz path ou forma serializados (§5.2). O worker reconstrói um `BLPathView` sobre *views* nativas (`Uint8List` de comandos, `Float64List` de vértices), sem cópia adicional. Depois chama `add_filled_path_edges` / `add_stroked_path_edges` com o `SharedFillState`/`SharedStrokeState` nativos, decodificados para os objetos Dart do edge builder. Esse custo é constante por job e pode ir para cache por endereço.
- **Texto**: nas Fases 1–3 fica **no produtor**: o shaping e as arestas são construídos na gravação, como os paths pequenos. É funcionalmente igual, com os mesmos pixels, e só muda quem constrói as arestas. Na Fase 5:
  1. `BLFontData` carregada em memória nativa;
  2. cada isolate mantém um cache `faceUniqueId → BLFontFace` criado sobre os mesmos bytes;
  3. o job carrega `faceId`, a matriz e o tamanho da fonte, e o glyph run serializado;
  4. o shaping de texto bruto (UTF-8/16/32) também pode ir para o worker, como no upstream (`glyph_buffer.set_text` + `font.shape`).

### 6.5 GC e alocação

- Num grupo de isolates o heap é compartilhado internamente e as coletas são operações de safepoint do grupo. **Uma coleta disparada por qualquer isolate pausa todos os workers**. Medir na Fase 0 com `--verbose-gc` / timeline.
- **Regra**: o laço do worker, e os caminhos `process_jobs`/`process_band`, não alocam no estado estável. Para isso:
  - `WorkData`, `AnalyticRasterizer`, `ProcData`, `SlotData` (em `Int32List` privado) e o pool de arestas ativas são pré-alocados e reutilizados;
  - nada de closures, iteradores nem `List` temporárias.
- O `edge builder` aloca hoje? É preciso auditar (`BLPath` temporário de `tmp_path[3]` → reutilizado por worker, como o upstream).
- Um teste de regressão roda N lotes e confere que o contador de alocações (VM service, `getAllocationProfile`) não cresce nos isolates workers.
- Workers bloqueados em `BLFutex.wait` (não-leaf) estão em safepoint e não atrasam o GC. Por isso a espera **não pode** ser leaf, e os spins são curtos (≤ 32 iterações, como o upstream).

### 6.6 Encerramento, `kill` e saída do processo

- `releaseThreads` devolve os isolates ao pool. `BLThreadPool.cleanup()` (equivalente a `BL_RUNTIME_CLEANUP_THREAD_POOL`) faz `fetch_or(QUITTING)` + wake em cada slot.
- **Risco**: um isolate bloqueado numa chamada nativa não processa `Isolate.kill` nem o desligamento da VM até voltar ao Dart.
  - **Mitigação**: o worker ocioso espera com **timeout** (ex.: 200 ms) e volta ao Dart a cada estouro. A verificação de interrupções do isolate roda nesse retorno, então `kill` e o shutdown da VM funcionam.
  - O custo é um despertar a cada 200 ms por worker ocioso. Pode ser configurado, e desligado quando houver `cleanup()` explícito.
  - A Fase 0 inclui o teste "processo termina com workers ociosos" em todos os hosts.
- **Memória nativa**:
  - O contexto e o pool têm `NativeFinalizer` como rede de segurança. O finalizador só pode liberar regiões quando nenhum lote está em voo.
  - Com flush síncrono isso é garantido, porque `end()`/`flush` retornam com os workers ociosos.
  - Na Fase 5, o lote em voo segura o contexto: o `Future` do `flushAsync` referencia o objeto.

### 6.7 Custo esperado e limites

- A fase 2 é Dart puro (rasterizador analítico, hoje 2,7–3× o upstream) mais as chamadas JIT. A escala deve ser próxima de linear até a banda de memória.
- O teto vem de três lugares:
  - o produtor, que grava comandos e constrói arestas de paths pequenos e texto;
  - as pausas de GC do grupo;
  - a duplicação de estáticos por isolate.
- O custo fixo por lote (wake de n workers, barreiras, decodificação de `FetchData` por worker) penaliza cenas pequenas, como no upstream (8×8 fica mais lento com 4T). O `bench` precisa reportar o ponto de equilíbrio.

---

## 7. Modo B — threads nativas

### 7.1 O que pode ser nativo

| Componente | Hoje | No modo B | Justificativa |
|---|---|---|---|
| `fill_func` (pipelines JIT) | nativo (asmjit/UJIT) | nativo, chamado direto pelo código gerado | já validado contra o JIT do upstream |
| Fills de caixa (`fill_box_a/u`, `fillBoxMaskA`) | Dart | **nativo** (trivial: monta `FillData` e chama `fill_func`) | sem rasterização |
| `process_band` + bitset `pending` + matcher `qy0` | Dart | **nativo** (escalar; depois o matcher SIMD do upstream) | é o laço de controle da fase 2 |
| `CommandProcAsync::fill_analytic` + `AnalyticRasterizer` (modo banda, `kBandOffset/kRecordMinXMaxX/kBandingMode` e a variante sem banda) | Dart | **nativo, gerado com UJIT** | é o núcleo de custo da fase 2; sem ele não há paralelismo útil |
| Laço do worker, protocolo de §5.5, `thread_started/done` | — | **nativo** (gerado), chamando os stubs de §5.4 | threads nativas não executam Dart |
| Edge builder, stroker, curvas, transformações, fontes/shaping | Dart | **continua Dart** (produtor ou workers do modo A) | milhares de linhas validadas bit a bit; gerar isso é desproporcional |
| Gravação, estados, `FetchData`, retenção | Dart | Dart (produtor) | só o produtor toca objetos Dart |

**Alternativas descartadas**:

1. **Rasterizar em Dart (produtor) e compor em threads nativas.** É um pipeline de 2 estágios, com ganho máximo de ~2×, e exige um buffer de cobertura por (comando, banda) em vez de um zero buffer por worker, porque o upstream alterna rasterização e composição por comando dentro da banda.
2. **Só fills de caixa nativos.** Não acelera paths, que são o caso comum.
3. **Biblioteca C compilada.** O projeto é Dart + asmjit, sem toolchain nativa.

### 7.2 Threads e código gerado

- **Criação**:
  - POSIX: `pthread_create` via FFI (Linux/Android: `libc.so.6`/bionic, ou `libpthread.so.0` em glibc < 2.34; macOS/iOS: `DynamicLibrary.process()`), com `pthread_attr_setstacksize` sondado como no upstream.
  - Windows: `CreateThread` (`kernel32.dll`).
  - A rotina de entrada é **código asmjit** (`worker_main(WorkerCtl*)`): o laço da §5.5 com `process_work_data` nativo.
  - A criação é **síncrona**: diferente do modo A, não precisa de aquecimento.
- **Um módulo gerado por contexto/configuração**, compilado uma vez pelo produtor no `PipeDynamicRuntime` (mesmo `JitRuntime`):
  - `worker_main`;
  - `process_work_data_bands(WorkData*, RenderBatch*)`: só a fase 2. A fase 1 é Dart, ver §7.4;
  - `process_band`, `fill_analytic_band`, `rasterize<...>`, `advanceToY`, `fill_box_*`.

  O layout vem do `mtlayout.dart` (§5.2), o mesmo que os acessores Dart usam.
- **W^X e cache de instruções**:
  - No Apple Silicon (`MAP_JIT`, `pthread_jit_write_protect_np`, permissão **por thread**), o produtor pode compilar um pipeline novo enquanto threads nativas executam outros: elas continuam vendo RX.
  - No AArch64, quem grava código faz a manutenção de cache (o asmjit já faz). Cada worker executa `isb` ao pegar um lote (`instructionSync`, §5.5), para não usar instruções obsoletas de código publicado entre lotes. Isso vale para os dois modos: no modo A, o `isb` fica no stub FFI.
- **O código é gerado com UJIT** (o mesmo `UniCompiler` dos pipelines), com uma fonte para x86-64 e AArch64. A verificação de igualdade é idêntica à dos pipelines: listagem e execução.

### 7.3 O rasterizador nativo de bandas

- **Escopo**:
  - `AnalyticRasterizer::prepare`, `advanceToY`, `rasterize<kOptionBandOffset|kOptionRecordMinXMaxX|kOptionBandingMode>` e a variante sem `kBandingMode`, `save`/`restore` do estado da aresta;
  - o `fill_analytic` assíncrono inteiro (slots, `_pooled_edges`, `CommandStatus`);
  - a montagem de `FillData` analítico.
- **Estado por worker** em scratch nativo:
  - `SlotData[state_slot_count]`;
  - `pending[ceil(command_count/64)]`;
  - pool de `AnalyticActiveEdge` (lista livre numa arena nativa do worker, zerada a cada lote).
- **Bits na ordem privada** (MSB fora do x86): o pipeline lê direto, sem a inversão que o `JitPipelineCall` faz hoje.
- **Validação em três camadas**:
  1. **Unidade**: o rasterizador nativo × o Dart nos 662 casos de `blend2d_raster_fill.txt` e nas 3000 linhas. Bandas e alturas iguais às do upstream; células, bits e caixa por banda comparados.
  2. **Fase 2 isolada**: `process_work_data_bands` nativo × Dart sobre os mesmos lotes gravados (hash do destino).
  3. **Contexto**: modo B × upstream MT (§9).
- **Tamanho estimado**: a parte banda do `analyticrasterizer_p.h` (~1000 linhas de template) mais `rendercommandprocasync_p.h` (~500). É grande, mas delimitado. É o mesmo tipo de trabalho já feito com os pipelines.

### 7.4 Entrega de trabalho Dart → nativo

**Variante B1** (Fase 4): jobs no produtor.

- No flush, o produtor (Dart) executa a fase 1 **inteira** antes de publicar o lote: processa todos os jobs em ordem na fatia 0, ou seja, o `process_jobs` com n = 0.
- Em seguida publica a fase 2 aos workers nativos, sem barreira de jobs (`jobs_running = 0`), e entra como worker 0 chamando o mesmo `process_work_data_bands` nativo via FFI **não-leaf**: ele roda bastante tempo e não deve bloquear o GC de outros isolates.
- A saída é igual: quem constrói as arestas não importa (D3).

**Variante B2** (híbrido A+B, Fase 5): jobs em isolates do modo A, bandas em threads nativas.

- O lote tem duas listas de participantes: isolates (fase 1) e threads (fase 2).
- A barreira de jobs passa a contar os isolates. As threads nativas esperam em `futex_jobs_finished` como no upstream.

**Variante B3** (Fase 5): lotes em pipeline (Disruptor de 2 slots).

- O produtor grava, e constrói arestas, do lote N+1 enquanto as threads nativas fazem as bandas do lote N.
- A ordem entre lotes é garantida porque as threads só começam as bandas de N+1 depois de terminar as de N (sequência de lote).
- As fatias de arestas do produtor alternam entre dois slots. A liberação da `FetchData` de N acontece quando o produtor observa `batch_done_seq ≥ N`, por polling barato na gravação ou no próximo flush.
- `flush(SYNC)` espera os dois slots.

**`flushAsync()`** (extensão do port, opcional): um `NativeCallable<Void Function(Int64)>.listener` cujo ponteiro fica no `WorkerSync`. O último worker a chamar `thread_done` o invoca com o `batch_id`; a mensagem chega no event loop do produtor e completa o `Future`. Disponível desde o Dart 3.1. O listener precisa ser fechado no `end()`, porque mantém o isolate vivo.

### 7.5 Filas

Não há fila de comandos concorrente: o lote é publicado inteiro (§3.1). As "filas" de Dart → nativo são:

1. o `WorkerSlot` por thread, com protocolo de flags;
2. o contador FAA de jobs;
3. na Fase 5, um anel SPSC de 2 lotes com sequência publicada/consumida.

São todos estruturas de um escritor, sem ABA e sem reclamação.

### 7.6 SDKs mais novos e detecção de recursos

| Recurso | SDK | Uso | Detecção |
|---|---|---|---|
| `NativeCallable.listener` | 3.1 | `flushAsync`, notificação de erro de thread nativa | disponível no mínimo (3.6.2) |
| `NativeCallable.isolateLocal` | 3.2 | não necessário | — |
| `Pointer.asTypedList(finalizer:)` | 3.1 | imagens nativas | disponível |
| Atomics em `Pointer` (proposta) | não lançado | substituir stubs FFI de §5.4 (menos custo por chamada, inlining) | biblioteca separada `threading/atomics_sdk.dart` selecionada por *conditional import* quando existir um `dart.library.*` correspondente; senão, stubs |
| `dart:concurrent` (`Mutex`/`ConditionVariable`) | presente, bloqueado sem `--experimental-shared-data` e fora de dev/main | nada no núcleo | não importar no pacote: o *import* aborta a VM no stable |
| `NativeCallable.isolateGroupBound` / `Isolate.runShared` / campos `vm:shared` | experimentais | futuro: código Dart em threads nativas (permitiria jobs Dart em threads de B sem isolates) | pacote/branch experimental com restrição de SDK; nunca no caminho padrão |

**Regra**: o pacote compila e roda no 3.6.2 sem flags. Recursos novos entram como implementações alternativas da mesma interface (`BLAtomic`, `BLFutex`, `WorkerBackend`), escolhidas em tempo de compilação por *conditional import* ou por um segundo *entrypoint*, e em tempo de execução por `Platform.version` quando a API existir mas puder estar desligada.

### 7.7 Plataformas

| Host | Modo A | Modo B | Observações |
|---|---|---|---|
| macOS arm64 / x86-64 (Rosetta) | sim | sim | `os_sync_*` ≥ 14.4, senão `__ulock`/condvar; suítes Rosetta com `-j 1` |
| Linux x86-64 / arm64 | sim | sim | futex direto |
| Windows x64 | sim | sim | `WaitOnAddress`; `CreateThread`; `VirtualAlloc` reserve/commit |
| Android arm64 | sim | sim | futex via syscall; atenção a SELinux e W^X |
| iOS | sim | não (JIT proibido) | `os_sync_*` (17.4+) ou condvar |
| ia32 / arm32 (QEMU) | sim (pipeline de referência) | não | ponteiros de 32 bits nas views; reserva de arestas pequena |
| riscv64 (QEMU) | sim (referência) | não (sem JIT no port) | atomics LR/SC emulados pelo QEMU; timeouts generosos |

---

## 8. Plano em fases

Cada fase termina com testes verdes em todos os hosts do CI e com o `roteiro_blend2d.md` atualizado.

**Fase 0 — Fundações** (pré-requisito dos dois modos)

- **0.1** Primitivas (outro agente): `BLAtomic`, `BLFutex` com backends e timeouts, testes litmus e de estresse (contador com N isolates, ping-pong de wake, barreira repetida 10⁶×) em macOS/Linux/Windows/QEMU.
- **0.2** Imagens em memória nativa (`BLImage` com pixels `calloc` alinhados a 64 + finalizer). O `JitPipelineCall` passa a apontar para os pixels reais, e a suíte ST inteira continua bit a bit igual.
- **0.3** `EdgeArena` sobre região reservada, zero buffer nativo e rasterizador com ordem de bits privada. Testes do rasterizador inalterados; o JIT sem cópias no caminho analítico.
- **0.4** Microbenchmarks (`tool/bench_blend2d_threading.dart`):
  - spawn de isolate (AOT/JIT);
  - latência de wake entre isolates e entre threads nativas;
  - custo de chamada FFI leaf/não-leaf;
  - pausa de GC do grupo com N isolates ociosos ou em laço;
  - RSS por isolate;
  - teste de saída do processo com workers ociosos.

  **Critério**: números registrados, e decisão de timeout ocioso e spin.

**Fase 1 — Assíncrono com um worker** (`thread_count = 1`, sem concorrência)

- Portar:
  - `RenderBatch`, `RenderCommandQueue`, `RenderJobQueue`, `RenderCommand`, `RenderJob*` sobre a arena nativa (`mtlayout.dart` + teste de `offsetof`);
  - `WorkerManager` (pools, appenders, `finalize_batch`);
  - os ramos `kAsync` de `rastercontext.cpp` (enqueue, jobs, estados compartilhados, `FetchData` com `batch_id`/retain, `handle_queues_full_or_pools_exhausted`, `flush_render_batch`);
  - `JobProc`, `CommandProcAsync`, `WorkerProc` (Dart);
  - `WorkerSynchronization` com n = 0.
- **Validação**: `context_dump` do upstream com `thread_count = 1` × port, nas 496 cenas mais cenas novas de MT (§9). Isso valida lotes, jobs, bandas, slots, retenção e liberação **sem nenhuma thread**.

**Fase 2 — Modo A**

- `BLThreadPool` de isolates com `warmUp`, `acquire`/`release`, `cleanup`, `kIsolatedThreadPool`, `THREAD_POOL_EXHAUSTED`/`FALLBACK_TO_SYNC`. Laço do worker, protocolo de §5.5, try/finally, watchdog.
- Pipelines nos workers: trampolim JIT e referência com decodificação de `FetchData`.
- Jobs de geometria em isolates; texto no produtor.
- **Validação**:
  - port × upstream com `thread_count` 2, 4, 8;
  - port MT × port `thread_count = 1`;
  - teste de caos (100× por cena);
  - auditoria de alocação nos workers.
- **Benchmarks**: §10.

**Fase 3 — Rasterizador de bandas nativo** (sem threads ainda)

- Geração UJIT do `fill_analytic` de banda + `process_band` + fills de caixa (`process_work_data_bands`).
- Ativação no worker 0 do modo A/Fase 1 (o produtor chama o nativo via FFI) para validar contra o caminho Dart nas três camadas da §7.3.
- Listagens x86-64 (SSE2/AVX2) e A64 registradas, como as dos pipelines.

**Fase 4 — Modo B**

- Threads nativas (pthread/CreateThread), `worker_main` gerado, pool nativo, variante B1 (jobs no produtor).
- `threadingBackend: auto` passa a preferir B nos hosts com JIT.
- **Validação**: igual à Fase 2, com os dois backends lado a lado.

**Fase 5 — Otimizações e extensões**, cada uma isolada e com validação de igualdade:

- B2 (híbrido A+B) e B3 (lotes em pipeline);
- `flushAsync` via `NativeCallable.listener`;
- texto em workers (cache de faces por isolate);
- matcher SIMD do `process_band`;
- experimento de bandas por FAA global (§3.2) e bandas consecutivas;
- ajuste de `command_queue_limit` e de altura de banda: só se o upstream mudar, para manter a igualdade;
- troca dos stubs FFI por atomics do SDK quando estáveis.

---

## 9. Estratégia de validação

1. **Dados do upstream MT.**
   - Estender `tool/upstream_blend2d/context_dump.cpp` com `CONTEXT_DUMP_THREADS=N` (`cci.thread_count = N`; flag opcional `CONTEXT_DUMP_ISOLATED_POOL`). Combinado com `CONTEXT_DUMP_JIT`, gera `test/data/blend2d_context_mt{1,2,4,8}[_jit].txt` via `tool/gen_blend2d_data.dart`/`gen_blend2d_jit_data.dart`.
   - Também gravar, para cada cena, o hash do upstream **ST**, para listar onde ST ≠ MT no próprio upstream. Esse é o dado que decide a pergunta do §2.8. A lista vira comentário nos testes, como os desvios já documentados.
2. **Cenas novas específicas de MT**, também no `context_dump`:
   - mais de 10240 comandos (vários lotes);
   - paths com mais de 10 vértices (jobs), strokes (jobs de stroke com estados estendidos), texto longo (> 256 bytes);
   - patterns e gradientes reutilizados entre lotes (retenção por `batch_id`), máscaras (`FillBoxMaskA` com retenção de imagem);
   - save/restore e clip atravessando flushes;
   - imagens baixas (altura de banda reduzida por `thread_count`), imagens altas (muitas bandas) e largas (banda mínima de 8);
   - erros no meio do lote (geometria inválida, OOM simulado por fatia pequena).
3. **Matriz de testes**: {modo A, modo B} × {`thread_count` 1, 2, 4, 8} × {JIT, referência} × {PRGB32, XRGB32, A8}, contra os dados do upstream com o mesmo `thread_count`. O caos (§5.7) roda em subconjunto no CI e completo localmente.
4. **Invariantes de debug**:
   - dono por banda (D2);
   - canários nas fronteiras de arenas e fatias;
   - assert de "nenhum worker escreve fora da sua fatia/banda" (o rasterizador nativo, em build de debug, checa limites);
   - verificação de que o produtor não alterou o lote após publicá-lo (hash da arena antes e depois, em debug).
5. **Sem TSAN para Dart**: a disciplina de posse (§5.6) substitui o detector. O código gerado do modo B pode ser testado em builds de debug com checagem de limites. Os stubs da §5.4 têm testes litmus.
6. **CI**:
   - o modo B só roda em x86-64/arm64 nativos (o AVX-512 só no CI, onde o host tem; ver memória do projeto);
   - QEMU (arm32/riscv64) e ia32 rodam o modo A com pipeline de referência, `thread_count` ≤ 4 e watchdog com folga.

---

## 10. Benchmarks

- **`tool/bench_blend2d_context.dart`** com `--threads 0,1,2,4,8 --backend isolates|native`, comparado ao `tool/upstream_blend2d/context_bench.cpp` com os mesmos `thread_count`.
  - Cargas no estilo `bl_bench`: `fillRect` alinhado/não alinhado, `fillPath` (polígonos e curvas), `strokePath`, texto, padrões e gradientes. Tamanhos de 8 a 256 px.
  - Saída: tempo por operação e **speedup relativo a `thread_count = 0`**, lado a lado com o do upstream.
  - Os hashes impressos batem com o upstream, como nos benchmarks atuais.
- **Custos fixos**:
  - flush vazio;
  - flush com 1 comando (latência de wake + barreiras);
  - custo de gravação por comando (Dart × upstream);
  - decodificação de `FetchData` por worker (modo A).
- **Específicos do modo A**: pausas de GC (contagem e soma) durante o benchmark, RSS por worker e tempo do primeiro lote após aquecimento.
- **Rasterizador nativo isolado** (Fase 3): × rasterizador Dart × upstream, no `tool/bench_blend2d_raster.dart`.
- **Gráfico de escala** (1–8 threads) por carga, no `doc/benchmark_report.md`.

---

## 11. Riscos

| Risco | Prob. | Impacto | Mitigação |
|---|---|---|---|
| Upstream ST ≠ MT em fetchers de ponto flutuante (fills divididos por banda) | média | baixo (a meta é MT = MT do upstream) | medir na Fase 1 (§9.1) e documentar |
| Pausas de GC do grupo dominam o modo A | média | médio | laço sem alocação, auditoria, modo B nos hosts com JIT |
| Isolate bloqueado em chamada nativa impede `kill` ou a saída da VM | média | alto (processo não termina) | espera ociosa com timeout, `cleanup()` explícito, teste na Fase 0 |
| Otimizador Dart içando leituras de memória nativa em laços | baixa | alto (deadlock) | só ler estado de sincronização via stubs FFI (opacos); nenhum spin em view |
| Chamadas leaf bloqueando safepoint | baixa | alto | `BLFutex.wait` e o `process_work_data_bands` do produtor são não-leaf; revisão de todas as ligações `isLeaf` |
| `Isolate.spawn` assíncrono × `begin()` síncrono | certa | médio | `warmUp` explícito; comportamento de pool esgotado do upstream; D5 garante a mesma saída |
| Duplicação de estáticos/tabelas por isolate (memória, tempo do 1º lote) | média | médio | medir; tabelas grandes em memória nativa compartilhada quando valer |
| Fontes e paths no heap Dart (não compartilháveis) | certa | médio | serialização na arena; texto no produtor até a Fase 5 |
| macOS < 14.4 sem `os_sync_*`; `__ulock` privado | média | baixo | caminho condvar (o upstream também usa condvar no macOS) |
| W^X/cache de instruções com threads executando código recém-gerado | baixa | alto | `isb` ao pegar lote; W^X por thread no Apple; compilação só no produtor |
| 32 bits: espaço de endereçamento para reservas | média | médio | reservas pequenas, flush por ocupação da fatia 0, OOM tratado como no upstream |
| QEMU: lentidão e escalonamento irregular escondendo ou provocando timeouts | alta | baixo | watchdog generoso, `thread_count` ≤ 4, testes sem dependência de tempo |
| Rosetta: suítes x64 precisam de `-j 1` | certa | baixo | já é a prática (memória do projeto) |
| Tamanho do rasterizador gerado (Fase 3) | média | médio | validação em camadas reaproveitando os dumps existentes |
| Divergência de layout entre Dart e o código gerado | baixa | alto | um único `mtlayout.dart` + teste de `offsetof` |
| APIs experimentais do SDK mudarem | alta | baixo | nunca no caminho padrão; interfaces substituíveis |

---

## 12. Referências

**Upstream e Blend2D**

- Blend2D, `blend2d/raster/*` e `blend2d/threading/*` (`referencias/blend2d-master`).
- Blend2D, "Multithreaded Rendering", https://blend2d.com/doc/multithreaded-rendering.html; "Performance", https://blend2d.com/performance.html.

**Filas, work stealing e Disruptor**

- M. M. Michael, M. L. Scott. *Simple, Fast, and Practical Non-Blocking and Blocking Concurrent Queue Algorithms*. PODC 1996, 267–275. DOI 10.1145/248052.248106.
- D. Vyukov. *Bounded MPMC queue*. 1024cores.net, ~2010 (consultar via Web Archive; domínio atual comprometido).
- A. Morrison, Y. Afek. *Fast Concurrent Queues for x86 Processors*. PPoPP 2013, 103–112. DOI 10.1145/2442516.2442527.
- C. Yang, J. Mellor-Crummey. *A Wait-free Queue as Fast as Fetch-and-Add*. PPoPP 2016. DOI 10.1145/2851141.2851168.
- R. Nikolaev. *A Scalable, Portable, and Memory-Efficient Lock-Free FIFO Queue*. DISC 2019, LIPIcs 146, 28:1–28:16. DOI 10.4230/LIPIcs.DISC.2019.28.
- R. D. Blumofe, C. E. Leiserson. *Scheduling Multithreaded Computations by Work Stealing*. FOCS 1994, 356–368; J. ACM 46(5):720–748, 1999. DOI 10.1145/324133.324234.
- D. Chase, Y. Lev. *Dynamic Circular Work-Stealing Deque*. SPAA 2005, 21–28. DOI 10.1145/1073970.1073974.
- N. M. Lê, A. Pop, A. Cohen, F. Zappa Nardelli. *Correct and Efficient Work-Stealing for Weak Memory Models*. PPoPP 2013, 69–80. DOI 10.1145/2442516.2442524.
- M. Thompson, D. Farley, M. Barker, P. Gee, A. Stewart. *LMAX Disruptor: High performance alternative to bounded queues for exchanging data between concurrent threads*. White paper, 2011. https://lmax-exchange.github.io/disruptor/disruptor.html.

**Atores e runtimes**

- C. Hewitt, P. Bishop, R. Steiger. *A Universal Modular ACTOR Formalism for Artificial Intelligence*. IJCAI 1973, 235–244.
- J. Armstrong. *Making reliable distributed systems in the presence of software errors*. Tese de doutorado, KTH, 2003.
- K. Lundin. *Inside the Erlang VM with focus on SMP*. Erlang User Conference 2008. Erlang/OTP, "Process Management Optimizations", https://www.erlang.org/doc/apps/erts/processmanagementoptimizations.md.
- Akka, "Dispatchers" e "Mailboxes", https://doc.akka.io/docs/akka/current/typed/dispatchers.html.
- S. Clebsch, S. Drossopoulou, S. Blessing, A. McNeil. *Deny Capabilities for Safe, Fast Actors*. AGERE! 2015, 1–12. DOI 10.1145/2824815.2824816.
- S. Clebsch, J. Franco, S. Drossopoulou, A. M. Yang, T. Wrigstad, J. Vitek. *Orca: GC and Type System Co-Design for Actor Languages*. PACMPL 1(OOPSLA), art. 72, 2017. DOI 10.1145/3133896.

**Reclamação de memória e modelos de memória**

- M. M. Michael. *Hazard Pointers: Safe Memory Reclamation for Lock-Free Objects*. IEEE TPDS 15(6):491–504, 2004. DOI 10.1109/TPDS.2004.8.
- K. Fraser. *Practical lock-freedom*. Tese, Univ. of Cambridge, UCAM-CL-TR-579, 2004. DOI 10.48456/tr-579.
- T. E. Hart, P. E. McKenney, A. Demke Brown, J. Walpole. *Performance of memory reclamation for lockless synchronization*. JPDC 67(12):1270–1285, 2007. DOI 10.1016/j.jpdc.2007.04.010.
- H.-J. Boehm, S. V. Adve. *Foundations of the C++ Concurrency Memory Model*. PLDI 2008, 68–78. DOI 10.1145/1375581.1375591.
- M. Herlihy, N. Shavit, V. Luchangco, M. Spear. *The Art of Multiprocessor Programming*, 2ª ed. Morgan Kaufmann, 2020.

**Futex e APIs do SO**

- H. Franke, R. Russell, M. Kirkwood. *Fuss, Futexes and Furwocks: Fast Userlevel Locking in Linux*. Ottawa Linux Symposium 2002, 479–495.
- U. Drepper. *Futexes Are Tricky*. Red Hat, rev. 1.4, 2008. https://www.akkadia.org/drepper/futex.pdf.
- Linux `futex(2)`, `futex_waitv(2)` (man7.org). Microsoft, `WaitOnAddress`/`WakeByAddressSingle`/`WakeByAddressAll` (learn.microsoft.com). Apple, `os_sync_wait_on_address` (developer.apple.com, macOS 14.4/iOS 17.4).

**Rasterização paralela**

- S. Molnar, M. Cox, D. Ellsworth, H. Fuchs. *A Sorting Classification of Parallel Rendering*. IEEE CG&A 14(4):23–32, 1994. DOI 10.1109/38.291528.
- S. Laine, T. Karras. *High-Performance Software Rasterization on GPUs*. HPG 2011, 79–88. DOI 10.1145/2018323.2018337.
- L. Seiler et al. *Larrabee: A Many-Core x86 Architecture for Visual Computing*. ACM TOG 27(3), art. 18 (SIGGRAPH 2008). DOI 10.1145/1360612.1360617.
- R. Li, Q. Hou, K. Zhou. *Efficient GPU Path Rendering Using Scanline Rasterization*. ACM TOG 35(6) (SIGGRAPH Asia 2016). DOI 10.1145/2980179.2982434.
- R. Levien. *A sort-middle architecture for 2D graphics*. Blog, 2020. https://raphlinus.github.io/rust/graphics/gpu/2020/06/12/sort-middle.html; Vello, https://github.com/linebender/vello.

**Dart**

- dart.dev, "Concurrency in Dart" / "Isolates" (https://dart.dev/language/concurrency).
- M. Thomsen. *Announcing Dart 2.15* (isolate groups, `Isolate.exit`), dez/2021. https://dart.dev/blog/announcing-dart-2-15.
- API: `TransferableTypedData` (2.4), `NativeCallable.listener` (3.1), `NativeCallable.isolateLocal` (3.2), `NativeCallable.isolateGroupBound` (experimental; `--experimental-shared-data` desde 3.14) — https://api.dart.dev.
- dart-lang/language, *Shared memory multithreading* (proposta), `working/333 - shared memory multithreading/proposal.md`.

---

## 13. Achados da implementação — Fase 3 e backend de threads nativas da Fase 4 (2026-12-05)

> Seção acrescentada pela implementação do modo B (rasterizador de bandas nativo, threads nativas e atomics de ARM32/RISC-V). As seções 1–12 continuam sendo a proposta; o que segue registra o que foi feito, os desvios e o que foi medido.

### 13.1 O que existe

- **`lib/src/blend2d/raster/native/`** (código gerado com o UJIT, x86-64 e AArch64):
  - `rasteremitter.dart`: `AnalyticRasterizer::prepare()`, `advanceToY()` e `rasterize<OPTIONS>()` emitidos inline (OPTIONS como constantes de geração, `goto` como labels, estado de 32 bits, divisões de 64 bits como o upstream, bits em `BitOrder::kPrivate`: LSB no x86, MSB no AArch64, o que os pipelines JIT leem sem inversão).
  - `bandemitter.dart`: `CommandProcSync::fill_analytic()` inteiro em código nativo (laço de bandas, arestas ativas, `fill_func` chamado do código gerado).
  - `bandprocemitter.dart`: `WorkerProc::process_commands()`/`process_band()` e o `CommandProcAsync` inteiro (`fill_box_a`, `fill_box_u` com `init_box_u_8bpc_24x8()` nativo, `fillBoxMaskA`, `fill_analytic` com slots, `advanceToY` e arestas ativas em pool).
  - `nativebatchlayout.dart`: `RenderCommand` (64 B), `RenderCommandQueue` (com o `signature[256]` da §5.2), `RenderBatch` e o `WorkData` nativo do worker.
  - `nativesync.dart`: `NativeBandConfig.syncAnalyticFill` (opt-in) faz o contexto síncrono rodar `fill_analytic` dos pipelines JIT no código gerado.
  - `nativebands.dart`: `NativeBandRenderer`, a ponte até a Fase 1 gravar lotes em memória nativa: grava os comandos do contexto síncrono (caixas, caixas com máscara, analíticos de pipelines JIT) num lote nativo e o processa com `process_bands()` na thread do usuário (worker 0) e em `n − 1` threads nativas (banda `b` no worker `b mod n`, protocolo `thread_done`/`wait_for_threads_to_finish` do upstream). Um comando que não roda nativo faz flush e segue pelo caminho Dart (a ordem é preservada); o lote faz flush em 10240 comandos (`command_queue_limit`).
- **`lib/src/blend2d/threading/nativethread.dart`**: `BLNativeThreadBackend`, `BLNativeThread`, `blNativeThreadPoolGlobal()`. Threads criadas por FFI (`pthread_create` + `pthread_detach`; `CreateThread` no Windows) cuja rotina de entrada é o laço futex do upstream gerado com o UJIT, sobre o mesmo objeto de thread do backend de isolates (`run()`/`runNative()`/`quit()` do Dart sem mudança). O código gerado chama os atomics do `nativeatomic.dart` por endereço e *shims* de futex gerados (syscall `futex` no Linux, `os_sync_*`/`__ulock_*` no macOS, `WaitOnAddress` no Windows), executa `isb` ao pegar trabalho, aceita timeout ocioso opcional e sinaliza uma palavra `exited` ao sair.
- **Atomics de ARM32 e RISC-V 64** (`nativeatomic.dart`): `ldrex`/`strex` (`ldrexd`/`strexd`) entre `dmb ish`, `yield`, `isb sy`; AMOs `.aqrl`, laços `lr.aqrl`/`sc.rl`, loads/stores cercados por `fence`, `pause`, `fence.i`. Substituem os 64 mutexes globais nesses hosts. O código (e o de ia32) fica registrado com a desmontagem do LLVM como oráculo (`tool/gen_atomic_goldens.dart` → `test/data/nativeatomic_goldens.txt`); executa só nos jobs QEMU do CI.

### 13.2 Validação

| Camada | Dados | Resultado |
|---|---|---|
| `prepare`/`rasterize<OPTIONS>` (6 combinações de opções, bandas) | 3000 linhas de `blend2d_raster_lines.txt` | idênticas (arm64 e x86-64/Rosetta) |
| `advanceToY` | estados × alvos de todas as linhas preparáveis | idêntico ao Dart |
| `fill_analytic` síncrono nativo | 662 casos de `blend2d_raster_fill.txt` (células/bits por banda, sobras no zero buffer, máscaras) | idênticos ao upstream |
| Contexto síncrono + `fill_analytic` nativo | 496 cenas de `blend2d_context.txt` | idênticas ao rasterizador Dart com os mesmos pipelines; no AArch64, idênticas ao upstream com JIT (`blend2d_context_jit_a64.txt`) |
| Fase de bandas nativa (lote gravado) com 1, 2 e 4 workers | 496 cenas | 495 idênticas ao contexto síncrono; `blit_7` difere por desenho do upstream (§13.3) |
| Código gerado | x86-64 SysV/Win64 e AArch64, gerado em qualquer host | tamanho + hash registrados (`blend2d_native_band_code.txt`) |

Os fills de caixa divididos por banda (incluindo gradientes radiais e cônicos, com o JIT) deram o mesmo resultado do síncrono em todas as cenas: o risco da §2.8 não apareceu nos dados atuais. O teste de MT × upstream MT continua dependendo dos dumps da Fase 1 (`CONTEXT_DUMP_THREADS`).

### 13.3 Desvios e achados

- **Bug do upstream no `CommandProcAsync::fillBoxMaskA`**: o síncrono escolhe `alpha >= 255 ? kVMaskA8WithGA : kVMaskA8WithoutGA`; o assíncrono escolhe o contrário, então com alpha global < 255 a máscara é tratada como já multiplicada e o alpha global é ignorado. O port segue o assíncrono do upstream (fidelidade ao MT); a cena `blit_7` (máscara com alpha global 0,625) mostra a diferença. Falta provar rodando o upstream MT (depende do `context_dump` com threads).
- `FillAnalytic.edges` é um índice de palavra de 64 bits na memória de arestas do lote (`edge_base + 4·i`); os elos de `EdgeVector` são os índices de 32 bits do `EdgeArena`. O `_source.fetch_data` aponta direto para a `FetchData` do pipeline; `FillBoxMaskA.mask_image_i` aponta para um registro com `pixel_data`, `stride` e `depth`.
- A ponte (`NativeBandRenderer`) não retém estilos, máscaras nem imagens de pattern: eles não podem mudar antes do flush. Os LUTs de gradiente (imutáveis depois de preenchidos) são copiados uma vez por lote; a `FetchData` é compartilhada por comandos consecutivos com o mesmo estilo.
- O laço de `process_band` é o escalar do upstream (sem o *matcher* SIMD); bandas consecutivas por worker continuam desligadas, como no upstream.
- Threads nativas: sem timeout ocioso por padrão (como o upstream; §6.6 só exige timeout no modo A); a função de saída roda no isolate criador quando ele observa `exited` (assíncrona, como no backend de isolates); o processo termina com threads nativas ociosas (teste com subprocesso). O código gerado nunca é liberado.
- Hosts sem JIT de 64 bits ou sem futex: `BLNativeThreadBackend.isAvailable == false`; a fase de bandas nativa não é usada (o contexto segue síncrono ou no modo A).

### 13.4 Desempenho

`tool/bench_blend2d_native_bands.dart` (AOT, M4, 512×512 PRGB32, formas de 32 px, pipelines JIT, melhor de 3; máquina com carga de outros processos, então os números oscilam ~10–20%). Chamadas por segundo:

| Carga | síncrono | `fill_analytic` nativo | bandas, 1 worker | 2 | 4 | 8 |
|---|---:|---:|---:|---:|---:|---:|
| FillRectA sólido | 1 334 134 | 1 348 163 | 3 540 450 | 4 290 925 | 4 755 112 | 4 814 636 |
| FillRectU sólido | 480 538 | 478 080 | 2 327 747 | 2 953 337 | 3 163 056 | 3 627 789 |
| FillRectRot sólido | 327 097 | 517 866 | 699 056 | 997 158 | 1 199 113 | 1 143 511 |
| FillTriangle sólido | 441 209 | 713 470 | 1 129 944 | 1 572 327 | 1 775 253 | 1 877 229 |
| FillPolygon sólido | 337 388 | 505 306 | 664 496 | 936 637 | 1 039 771 | 1 087 429 |
| FillCircle sólido | 270 742 | 410 349 | 473 619 | 625 821 | 659 109 | 655 738 |
| StrokeCircle sólido | 120 151 | 158 427 | 166 394 | 189 077 | 184 521 | 184 015 |
| FillText sólido | 48 082 | 54 490 | 46 801 | 52 163 | 47 354 | 41 081 |
| BlitScaled | 63 899 | 69 582 | 74 362 | 134 534 | 191 907 | 297 111 |
| FillRectU linear | 399 928 | 398 637 | 861 586 | 1 176 263 | 1 335 916 | 1 393 340 |
| FillPolygon radial | 100 589 | 209 976 | 291 231 | 261 151 | 279 904 | 576 535 |
| FillTriangle pattern | 411 540 | 659 652 | 771 159 | 965 997 | 1 008 675 | 1 032 258 |

Leitura: o `fill_analytic` nativo sozinho dá 1,0–2,1× sobre o rasterizador Dart; gravar em lote e rodar a fase de bandas nativa (1 worker) dá até 4,8× (caixas não alinhadas: os fills por banda saem do Dart). Com formas pequenas o produtor Dart (gravação, edge builder, stroker, texto) passa a ser o gargalo e a escala com threads satura em 2–4 workers (≈1,1–1,5× sobre 1 worker; até 4× em `BlitScaled`, onde o pipeline domina). Isso confirma a §7.4: o próximo ganho vem de tirar a fase de jobs do produtor (B2, jobs em isolates) e de lotes em pipeline (B3). Texto não ganha (o shaping e as arestas ficam no produtor).

### 13.5 Pendências

- ~~Consumir os lotes da Fase 1 no lugar da ponte~~ (feito, §14.1); jobs em isolates (B2) e lotes em pipeline (B3).
- `fetch_func != nullptr` (dois estágios) continua `TODO`, como no upstream.
- Matcher SIMD do `process_band` e bandas por FAA global (Fase 5).

## 14. Achados da implementação — Fases 0.3, 1 e 2 e integração com o modo B (2026-12-05)

> Seção acrescentada pela implementação do modo assíncrono (lotes, jobs, modo A) e da sua ligação com a fase de bandas nativa da §13. As seções 1–12 continuam sendo a proposta.

### 14.1 O que existe

- **Fase 0.3**: `EdgeArena` com modo região (`raster/edgestorage.dart`): uma região de memória virtual reservada por anexação do contexto (`support/virtualmemory.dart`: `mmap` com `MAP_NORESERVE`; `VirtualAlloc` reserve + commit sob demanda no Windows), uma fatia por worker (fatia 0 = thread do usuário). Os blocos lógicos ficam nas mesmas posições relativas do modo lista, então os vetores de arestas são divididos nos mesmos pontos do upstream; fatia esgotada → `EdgeArenaExhausted` → `BL_ERROR_OUT_OF_MEMORY`. Fatias de 256 MiB (64 bits) / 16 MiB (32 bits), reduzidas pela metade até 1 MiB se a reserva falhar. O contexto síncrono continua com a lista Dart. `support/nativearena.dart`: arena de memória nativa (blocos de 128 KiB) para lote, filas, jobs, estados e `FetchData`.
- **Fase 1** (port fiel de `renderbatch_p.h`, `renderqueue_p.h`, `rendercommand_p.h`, `renderjob_p.h`, `renderjobproc_p.h`, `rendercommandprocasync_p.h`, `workermanager*`, `workerproc.cpp`, `workersynchronization*`, estados compartilhados de `statedata_p.h` e os ramos `kAsync` de `rastercontext.cpp`):
  - `raster/mtlayout.dart`: **a definição única** do layout nativo (`RenderCommand` 64 B, `RenderCommandQueue` com o `signature[256]` do port no fim, `RenderJob*`, `RenderBatch`, `Shared*State`, `RenderFetchData`, registro da máscara, `WorkerSynchronization`, slot do worker). Conferido com `offsetof()` do upstream (`tool/upstream_blend2d/mtlayout_dump.cpp` → `test/blend2d/mt/mtlayout_test.dart`, 101 membros). `raster/native/nativebatchlayout.dart` agora deriva dele (o código gerado da §13 foi regenerado).
  - `raster/workermanager.dart`, `workersynchronization.dart` (futex e portável, espera em fatias de 1 s com *watchdog* opcional), `workerproc.dart`, `rendercommandprocasync.dart`, `renderjob.dart`, `renderjobproc.dart`, `rastercontext_async.dart` (`part` de `rastercontext.dart`: enqueue, retenção de `FetchData` por `batch_id`, `handle_queues_full_or_pools_exhausted`, `flush_render_batch`, jobs de geometria e stroke, estados compartilhados).
  - `raster/mtfetchdata.dart`: a `RenderFetchData` Dart é escrita uma vez por lote na arena (cabeçalho + `FetchData` no layout `PipeLayout.p64`); workers de referência a decodificam de volta (views tipadas da mesma memória, cache por lote).
  - `raster/mtpipeline.dart`: chamada de pipelines pelos workers — JIT por endereço (FFI *leaf*, `ContextData`/`FillData` escritos em scratch nativo do worker, bits invertidos in-place no AArch64 como o `JitPipelineCall`), referência resolvida pela `Signature` no `PipeStaticRuntime` do isolate.
- **Fase 2 (modo A)**: os workers 1..n são isolates do pool global (`rasterWorkerThreadEntry` é função embutida do pool). Cada isolate monta o seu `WorkData` a partir do slot nativo (região de arestas, destino, bandas) e o guarda em cache por slot + id da anexação; o laço não aloca por comando/banda (alocações pequenas por job e por lote: views e o caminho do job). `BLContext.warmUpThreads(n)`; `BLContextCreateInfo.threadCount` com a semântica do upstream; `threadingBackend` (`kAuto`, `kIsolates`, `kNativeThreads`).
- **Integração com o modo B**: com `kNativeThreads` (ou `kAuto` em hosts com JIT, fase de bandas nativa e threads nativas) o flush processa os jobs na thread do usuário e roda a fase de bandas gerada (`NativeBandPhase`, extraída do `NativeBandRenderer`) na thread do usuário + threads nativas, sobre o mesmo `RenderBatch` (variante B1). O `NativeBandRenderer` fica só como ponte de contextos síncronos.

### 14.2 Validação

- `tool/upstream_blend2d/context_dump.cpp`: `CONTEXT_DUMP_THREADS=N` e `CONTEXT_DUMP_SET=mt` (98 cenas novas: vários lotes de 10240 comandos, centenas de jobs de path/stroke/forma, texto > 256 bytes, estilos reutilizados entre lotes, máscaras com alpha global, save/restore e clip atravessando flushes, imagens altas/largas/minúsculas, aleatórias com flush) com as operações compactas `MANY`, `FL` e `LTX`. Dados: `blend2d_context_mtscenes.txt` e `blend2d_context_mt{1,2,4,8}[_jit_a64].txt` (`tool/gen_blend2d_data.dart contextmt|contextmtjit`).
- `test/blend2d/mt/context_mt_test.dart` (≈2 min): 594 cenas (496 + 98) × N ∈ {1, 2, 4, 8}:
  - pipelines de referência, workers isolates: **594/594 iguais ao upstream MT** com o mesmo N (exceto `mt_size_1` em PRGB32, que tem UB do upstream — divisão por zero em `init_pattern_affine` com área de altura 0);
  - pipelines JIT (AArch64), isolates: **iguais ao upstream MT JIT** em todas as cenas (excluídas as que dependem do alinhamento do destino no próprio upstream: `rnd30`/`mt_rnd3` em A8, e as `nondeterministic` dos dados);
  - pipelines JIT, threads nativas: iguais em todas as cenas não-A8 (A8 pulado: o SrcCopy analítico A8 do JIT do upstream depende do alinhamento do buffer de células, que muda entre os zero buffers dos workers nativos);
  - hosts com JIT que não são AArch64 (x86-64/Rosetta): pixels do JIT com 4 threads = síncrono, exceto A8;
  - teste de caos (atrasos aleatórios antes de cada job, banda e barreira; 9 cenas × 3 sementes × N ∈ {2, 4, 8}): sem diferenças;
  - libm reproduzida também nos isolates (tabela nativa ordenada, instalada em cada worker do pool).
- **Upstream MT × upstream síncrono** (medido): os pixels só diferem em `blit_7` (XRGB32, A8) e `mt_styles_4` (A8) — `FillBoxMaskA` com alpha global: o assíncrono escolhe `kVMaskA8WithoutGA` com alpha 255 e `kVMaskA8WithGA` com alpha < 255; o síncrono faz o contrário e ignora o alpha global (confirma o achado da §13.3; o port segue cada modo). Os demais casos diferem só nos códigos de resultado/flags: no MT os jobs reportam erros pelas flags e o pipeline é resolvido antes das arestas existirem (`NOT_IMPLEMENTED` de comp ops mesmo quando a geometria some). Os fills de caixa divididos por banda (inclusive radial/cônico) deram os mesmos pixels: o risco da §2.8 não apareceu.

### 14.3 Bugs do upstream provados (patches em `tool/upstream_blend2d/patches/`, dados gerados com o upstream corrigido)

1. **`WorkData::revert_edge_builder()` não restaura o fim do bloco da arena** (`workdata_revert_edge_builder.diff`): o edge builder aloca vetores ascendentes a partir do fim do bloco, mas `save_state()` guarda só `_ptr` e `restore_state()` repõe `_end` no fim do bloco. No síncrono a arena é limpa a cada fill; no assíncrono, depois de um revert (render call ou job que falha), os próximos vetores ascendentes sobrescrevem os de comandos gravados antes no lote. O upstream lê arestas lixo e **trava** (`CONTEXT_DUMP_SET=mt CONTEXT_DUMP_THREADS=1`, cena `mt_state_2`, SIGSEGV; com ASAN, `BUS` em `fill_analytic`). O port salva e restaura o fim do bloco.
2. **`SyncWorkState` restaura só `_clip_box_d`** (`rastercontext_sync_work_state.diff`): os jobs que a thread do usuário processa trocam o clip do edge builder dela; depois do lote o `_clip_box_i` fica o do último job processado, e com 2+ threads isso depende do escalonamento (as cenas `mt_state_*` variavam de execução para execução com 8 threads). O port restaura com `set_clip_box()`.
3. Não-bug, mas registrado: com threads nativas o resultado A8 do JIT pode variar com o alinhamento do zero buffer (mesma causa do bug já conhecido do SrcCopy A8).

### 14.4 Desvios do port (sem efeito nos pixels)

- Jobs de path carregam cópia do path na arena do lote (o upstream retém o `BLPathImpl`).
- Texto: as arestas são construídas pela thread do usuário com a semântica do job do upstream (o pipeline é resolvido primeiro; erros de shaping/arestas não voltam como resultado).
- `RenderCommand::_source` aponta para o `pipeline_data` da `RenderFetchData` nativa (o que a fase de bandas nativa lê); o handle da `RenderFetchData` Dart fica no campo `style`.
- Buffers não nativos (dados externos de pattern/máscara) e LUTs de gradiente são copiados para a arena do lote; destinos que não estão em memória nativa renderizam síncrono.
- O contexto tem uma só tabela virtual; as funções internas despacham por `is_sync()`.
- Back-pressure extra: flush quando a fatia 0 de arestas passa de 75%.

### 14.5 Desempenho

`tool/bench_blend2d_context.dart` (AOT) × `tool/upstream_blend2d/context_bench.cpp` (`threads=N size=128`), M4 (10 núcleos), 512×512 PRGB32, 20 000 chamadas (2 000 de texto), melhor de 2 execuções; máquina com outros processos (oscilação de ~10–20%). Workers do port aquecidos com `BLContext.warmUpThreads`. Chamadas por segundo e, entre parênteses, o ganho sobre `thread_count = 0` do mesmo lado (no port com JIT o síncrono ainda usa o `JitPipelineCall`, que copia a `FetchData` a cada chamada; por isso `t=1` já ganha 1,2–2×).

**JIT** (chamadas/s; entre parênteses o ganho sobre thread_count = 0 do mesmo lado)

| carga | lado | t=0 | t=1 | t=2 | t=4 | t=8 |
|---|---|---:|---:|---:|---:|---:|
| FillRectA solid | upstream | 543 078 (1.0×) | 531 265 (1.0×) | 1 059 675 (2.0×) | 1 580 523 (2.9×) | 1 611 155 (3.0×) |
| FillRectA solid | port isolates | 390 785 (1.0×) | 499 338 (1.3×) | 907 112 (2.3×) | 1 334 401 (3.4×) | 1 440 092 (3.7×) |
| FillRectA solid | port nativo | — | 519 710 (1.3×) | 995 867 (2.5×) | 1 352 082 (3.5×) | 1 668 892 (4.3×) |
| FillRectU linear | upstream | 118 355 (1.0×) | 116 327 (1.0×) | 236 602 (2.0×) | 398 952 (3.4×) | 473 414 (4.0×) |
| FillRectU linear | port isolates | 93 560 (1.0×) | 108 438 (1.2×) | 214 445 (2.3×) | 357 724 (3.8×) | 451 365 (4.8×) |
| FillRectU linear | port nativo | — | 115 148 (1.2×) | 231 857 (2.5×) | 384 246 (4.1×) | 527 802 (5.6×) |
| FillTriangle solid | upstream | 353 970 (1.0×) | 345 110 (1.0×) | 678 337 (1.9×) | 1 013 477 (2.9×) | 1 099 276 (3.1×) |
| FillTriangle solid | port isolates | 150 522 (1.0×) | 204 069 (1.4×) | 386 772 (2.6×) | 584 283 (3.9×) | 715 180 (4.8×) |
| FillTriangle solid | port nativo | — | 310 578 (2.1×) | 581 818 (3.9×) | 795 071 (5.3×) | 930 189 (6.2×) |
| FillPolygon radial | upstream | 193 399 (1.0×) | 185 896 (1.0×) | 377 448 (2.0×) | 603 799 (3.1×) | 767 587 (4.0×) |
| FillPolygon radial | port isolates | 101 745 (1.0×) | 125 717 (1.2×) | 241 260 (2.4×) | 359 163 (3.5×) | 396 944 (3.9×) |
| FillPolygon radial | port nativo | — | 175 144 (1.7×) | 326 947 (3.2×) | 414 448 (4.1×) | 521 934 (5.1×) |
| FillCircle pattern | upstream | 188 201 (1.0×) | 181 352 (1.0×) | 365 891 (1.9×) | 566 345 (3.0×) | 748 238 (4.0×) |
| FillCircle pattern | port isolates | 88 694 (1.0×) | 107 170 (1.2×) | 208 464 (2.4×) | 312 578 (3.5×) | 387 589 (4.4×) |
| FillCircle pattern | port nativo | — | 154 300 (1.7×) | 255 856 (2.9×) | 302 572 (3.4×) | 335 627 (3.8×) |
| StrokeCircle solid | upstream | 161 002 (1.0×) | 150 874 (0.9×) | 293 105 (1.8×) | 499 055 (3.1×) | 591 949 (3.7×) |
| StrokeCircle solid | port isolates | 61 642 (1.0×) | 66 280 (1.1×) | 128 235 (2.1×) | 210 011 (3.4×) | 253 933 (4.1×) |
| StrokeCircle solid | port nativo | — | 98 570 (1.6×) | 134 854 (2.2×) | 159 928 (2.6×) | 165 034 (2.7×) |
| FillText solid | upstream | 155 276 (1.0×) | 142 788 (0.9×) | 276 882 (1.8×) | 348 248 (2.2×) | 416 291 (2.7×) |
| FillText solid | port isolates | 47 102 (1.0×) | 47 396 (1.0×) | 59 966 (1.3×) | 60 443 (1.3×) | 64 325 (1.4×) |
| FillText solid | port nativo | — | 55 166 (1.2×) | 59 848 (1.3×) | 55 192 (1.2×) | 45 256 (1.0×) |
| BlitScaled solid | upstream | 7 408 (1.0×) | 7 086 (1.0×) | 14 200 (1.9×) | 25 607 (3.5×) | 33 015 (4.5×) |
| BlitScaled solid | port isolates | 7 178 (1.0×) | 7 277 (1.0×) | 13 988 (1.9×) | 25 064 (3.5×) | 33 746 (4.7×) |
| BlitScaled solid | port nativo | — | 7 367 (1.0×) | 14 273 (2.0×) | 24 795 (3.5×) | 33 180 (4.6×) |

**Referência** (chamadas/s; entre parênteses o ganho sobre thread_count = 0 do mesmo lado)

| carga | lado | t=0 | t=1 | t=2 | t=4 | t=8 |
|---|---|---:|---:|---:|---:|---:|
| FillRectA solid | upstream | 116 187 (1.0×) | 118 282 (1.0×) | 231 909 (2.0×) | 358 173 (3.1×) | 367 130 (3.2×) |
| FillRectA solid | port isolates | 57 904 (1.0×) | 49 816 (0.9×) | 111 352 (1.9×) | 186 261 (3.2×) | 224 157 (3.9×) |
| FillRectU linear | upstream | 34 174 (1.0×) | 35 121 (1.0×) | 68 026 (2.0×) | 104 981 (3.1×) | 81 520 (2.4×) |
| FillRectU linear | port isolates | 21 328 (1.0×) | 20 251 (0.9×) | 42 048 (2.0×) | 70 944 (3.3×) | 91 702 (4.3×) |
| FillTriangle solid | upstream | 147 611 (1.0×) | 145 842 (1.0×) | 283 999 (1.9×) | 412 999 (2.8×) | 358 939 (2.4×) |
| FillTriangle solid | port isolates | 42 630 (1.0×) | 38 967 (0.9×) | 83 516 (2.0×) | 131 732 (3.1×) | 178 244 (4.2×) |
| FillPolygon radial | upstream | 82 429 (1.0×) | 78 642 (1.0×) | 163 613 (2.0×) | 256 634 (3.1×) | 196 990 (2.4×) |
| FillPolygon radial | port isolates | 21 062 (1.0×) | 14 246 (0.7×) | 41 798 (2.0×) | 66 468 (3.2×) | 91 778 (4.4×) |
| FillCircle pattern | upstream | 38 044 (1.0×) | 37 708 (1.0×) | 62 747 (1.6×) | 112 125 (2.9×) | 124 693 (3.3×) |
| FillCircle pattern | port isolates | 18 226 (1.0×) | 17 181 (0.9×) | 36 203 (2.0×) | 60 778 (3.3×) | 79 843 (4.4×) |
| StrokeCircle solid | upstream | 107 752 (1.0×) | 103 882 (1.0×) | 189 565 (1.8×) | 285 092 (2.6×) | 239 106 (2.2×) |
| StrokeCircle solid | port isolates | 35 923 (1.0×) | 33 842 (0.9×) | 69 061 (1.9×) | 109 338 (3.0×) | 137 488 (3.8×) |
| FillText solid | upstream | 120 231 (1.0×) | 117 942 (1.0×) | 214 195 (1.8×) | 247 067 (2.1×) | 246 987 (2.1×) |
| FillText solid | port isolates | 35 590 (1.0×) | 34 319 (1.0×) | 47 442 (1.3×) | 52 259 (1.5×) | 56 483 (1.6×) |
| BlitScaled solid | upstream | 4 055 (1.0×) | 4 080 (1.0×) | 7 498 (1.8×) | 12 919 (3.2×) | 11 160 (2.8×) |
| BlitScaled solid | port isolates | 2 560 (1.0×) | 2 467 (1.0×) | 4 951 (1.9×) | 8 300 (3.2×) | 11 102 (4.3×) |

Leitura:

- Formas de 128 px: o port escala como o upstream ou melhor (3,5–6,2× com 8 threads contra 3–4,5× do upstream; o upstream perde escala com 8 threads de referência nesta máquina). Com JIT, o modo B (bandas nativas) fica a 75–110% do upstream em paths e retângulos e o modo A a 50–90%; com pipelines de referência o modo A dá 25–60% do upstream (o rasterizador e os pipelines Dart dominam), mas escala até 4,4×.
- Texto e strokes pequenos não escalam no modo B (≤ 2,7×): o produtor faz os jobs (variante B1) e o shaping; no modo A os jobs de stroke vão para os isolates (até 4,1×). Texto fica no produtor nos dois modos (≈1,4×).
- Formas de 32 px (mesma ferramenta, `size=32`): o upstream ganha 2,1–4,4× com 8 threads; o port 3,7–8,9× sobre o seu síncrono com JIT (1,4–4,3× sobre `t=1`), limitado pelo produtor Dart (gravação ≈ 1–2 µs por comando).

### 14.6 Pendências

- Auditoria de alocação nos isolates com o VM service (contador estável por lote) e medida das pausas de GC do grupo.
- Jobs em isolates com bandas nativas (B2), lotes em pipeline (B3), `flushAsync`.
- Texto em workers (cache de faces por isolate).
- Dados MT JIT de x86-64 (só AArch64 tem dados do upstream).

---

## 15. Achados da implementação — Fase 5: variantes B2 e B3, `flushAsync`, texto nos workers e robustez (2026-12-05)

> Seção acrescentada pela implementação da Fase 5 (§8). As seções 1–12 continuam sendo a proposta; o que segue registra o que foi feito, os desvios e o que foi medido. Tudo aqui é adição do port onde o upstream não tem equivalente (variantes de backend, lotes em pipeline, `flushAsync`); onde o upstream tem a lógica (jobs de texto, barreiras), o port a segue.

### 15.1 O que existe

- **Variante B2 — `BLContextThreadingBackend.kHybrid`** (`raster/rastercontext_async.dart`, `workermanager.dart`, `workerproc.dart`):
  - Isolates do pool global fazem a fase de jobs junto com a thread do usuário, com o protocolo do upstream: `before_start(k, true)`, índice de job por `fetch_add`, `wait_for_jobs_to_finish()` contando `k + 1` participantes, `thread_done()`/`wait_for_threads_to_finish()` para os isolates. Os isolates rodam `rasterJobWorkerThreadEntry` (só a fase de jobs: `start_over()` da fatia, `process_jobs()`, `finished()`).
  - Depois da barreira de jobs, a fase de bandas gerada (§13) roda na thread do usuário + threads nativas, exatamente como na B1.
  - Só são acordados `k = min(isolates, job_count − 1)` isolates, e nenhum quando o lote tem 0 ou 1 job (eles não achariam trabalho). Não muda a saída (D3).
  - **Desvio do §7.4**: lá as threads nativas esperavam em `futex_jobs_finished`. Aqui a thread do usuário as acorda depois da barreira de jobs, porque o scratch por worker da fase de bandas nativa (o pool de arestas ativas) é dimensionado pelo número de vetores de arestas do lote, que só é conhecido depois dos jobs. Custa um despertar a mais por lote.
  - `kAuto` passa a escolher B2 quando há JIT, fase de bandas nativa, threads nativas **e** isolates já aquecidos no pool global (`pooledThreadCount() > 0`, ou seja, depois de `BLContext.warmUpThreads`); sem isolates aquecidos, B1 (não há espera por spawn). Interruptor: `hybridByDefault`.
- **Variante B3 — `BLContextCreateInfo.pipelinedBatches`** (com `kNativeThreads` ou `kHybrid`):
  - Dois `BatchStorage` (arena do lote, pool de `RenderFetchData` explícitas, tabelas de handles, fontes dos jobs de texto) e duas fatias da thread do usuário na região de arestas (a segunda é a última fatia).
  - No flush, depois da fase de jobs, a fase de bandas do lote N roda em `thread_count` threads nativas (o worker 0 também é uma thread nativa, com zero buffer próprio) e a thread do usuário volta a gravar o lote N+1 no outro storage e na outra fatia.
  - O flush seguinte (lote cheio, fatia cheia, `flush(SYNC)`, `end()`) espera o lote N antes da fase de jobs de N+1: os lotes continuam em ordem e as fatias dos isolates só são reaproveitadas depois que as bandas que as leem terminaram. `flush(SYNC)` e `end()` esperam o lote em voo; o flush por lote cheio não espera.
  - Se o pool nativo não entrega nenhuma thread, o contexto cai para B1/B2 sem pipeline. A saída não muda (o lote é só uma fronteira de ordem, D5).
- **`BLContext.flushAsync()`**:
  - Com B3, publica o lote e devolve um `Future` completado pelo último worker nativo do lote. O código gerado de `thread_done()` chama, antes de sinalizar `futex_bands_finished`, um `NativeCallable<Void Function(Int64)>.listener` cujo endereço está no bloco de sincronização da fase de bandas (`NativeBandSyncLayout.kOnBatchDone`), passando o número de sequência do lote.
  - A mensagem chega no event loop do produtor, que aposenta o lote: acumula erros, solta `FetchData`, máscaras e fontes, limpa a arena. O listener só mantém o isolate vivo enquanto há futures pendentes (`keepIsolateAlive`) e é fechado no `detach`.
  - Sem B3 (ou contexto síncrono), `flushAsync()` é `flush(SYNC)` com um `Future` já completo.
  - `NativeCallable.listener` existe desde o Dart 3.1, então está no SDK mínimo (3.6.2) e não precisa de detecção; em hosts sem threads nativas não há B3, e o caminho síncrono é usado.
- **Texto nos workers — port do `RenderJob_TextOp`** (`renderjob.dart`, `renderjobproc.dart`, `_unclippedTextAsync`):
  - `enqueue_fill_or_stroke_text()` / `enqueue_fill_or_stroke_glyph_run()` e `process_fill/stroke_text_job()` portados. O texto, ou os glyph ids e as placements (16 bytes cada, como `BLGlyphPlacementRawData`), vão para a arena do lote. O worker que pega o job faz `set_text()` no `glyph_buffer` da sua `WorkData`, `font.shape()` e `add_filled/stroked_glyph_run_edges()`, com o pipeline resolvido antes (semântica do upstream).
  - Layout em `mtlayout.dart` (`RenderJob_TextOp` de 96 bytes, conferido com o `sizeof` do upstream).
  - **Fontes**: o job aponta para um registro nativo por fonte e lote (`TextFontLayout`): handle do `BLFont` retido pelo lote, unique id e índice da face, endereço e tamanho de uma cópia nativa dos dados da fonte (uma por `BLFontData`, viva enquanto ele), tamanho, features e variations. A thread do usuário usa o `BLFont` retido. Um isolate reconstrói a face a partir da cópia nativa, com cache por unique id (nunca reutilizado; até 32 faces), e a fonte por registro e lote.
  - **Desvios**:
    - o texto é sempre copiado para a arena (o upstream converte texto maior que `BL_RASTER_CONTEXT_MAXIMUM_EMBEDDED_TEXT_SIZE` em `BLGlyphBuffer` na thread do usuário; o worker faz o mesmo `set_text()`);
    - `_glyph_run.reserved` guarda o tipo das placements (lista Dart `Int32List`/`Float64List`);
    - fontes cujos dados não estão em memória (`MemFontDataImpl`) continuam com as arestas construídas pela thread do usuário na gravação.
- **Robustez** (`rastercontext_async.dart`, `workersynchronization.dart`, `workermanager.dart`, `rastercontext.dart`):
  - Uma exceção na thread do usuário com workers rodando nunca deixa uma barreira sem a contribuição dela: `leaveJobsUnstarted()`/`leaveUnstarted()` para quem não entrou na fase de jobs ou não pôde ser iniciado, e `wait_for_threads_to_finish()` em `finally`.
  - O gerenciador fica `broken`: flushes seguintes não renderizam e devolvem `kErrorInvalidState`, para não reprocessar um lote pela metade.
  - O `detach` captura a exceção do flush, termina o desligamento e a relança.
  - `WorkerManager.reset()` só libera slots, sincronização, região de arestas, arenas e o listener depois que os workers ficam ociosos (espera até 10 s). Workers que não terminam ficam com a memória vazada, nunca liberada sob eles.
  - Gancho de teste: `BLRasterMtDebug.throwInFlush`.
- **Scratch da fase de bandas nativa sem zerar**: o pool de arestas ativas por worker é dimensionado por todos os vetores do lote. O `calloc` dele custava 22 ms em 2000 textos com 8 workers. Nada nele precisa estar zerado: os slots são inicializados na primeira banda do comando, os bits `pending` ficam cobertos pela máscara global até serem escritos e as arestas ativas são inicializadas ao serem alocadas. Agora usa `malloc`.

### 15.2 Validação

- `test/blend2d/mt/context_mt_test.dart`, pipelines JIT, contra os dados do upstream MT JIT (AArch64), com o mesmo N:
  - modo A, B1, B2 (N = 2, 8), B3 com jobs B1 (N = 1, 4) e B3 com jobs B2 (N = 2, 8);
  - **todas as cenas iguais**, agora **incluindo A8 com threads nativas** (antes pulado, ver §15.3), exceto `rnd30`/`mt_rnd3` em A8, que não são reproduzíveis no próprio upstream.
- Referência com N = 1, 2, 4, 8 e caos inalterados.
- `test/blend2d/mt/context_mt_variants_test.dart`:
  - B2: os isolates processaram jobs, com os mesmos pixels da B1;
  - B3: lotes em voo (`batchSeq > 1`), com os mesmos pixels;
  - A, B1, B2 e B3 (com jobs B1 e B2) dão os mesmos pixels com N = 1, 2, 8 numa carga com muitos jobs (strokes, paths com mais de 10 vértices, texto, gradiente) e lotes pequenos (`commandQueueLimit` 256);
  - `flushAsync()` com e sem pipeline, futures múltiplos;
  - caos com atrasos aleatórios nos jobs dos isolates e no produtor antes de esperar o lote em voo (B2, B3 + B1, B3 + B2; 3 sementes);
  - exceção num flush com workers ativos (modo A, B2, B3): o flush lança, os seguintes falham sem renderizar, `end()` desanexa, e um contexto novo renderiza igual ao de antes (os workers seguem sãos).

### 15.3 Achados

- **A8 com JIT, `rnd57`/4 threads**: não reproduz mais. Foram 0 diferenças em 2238 renderizações de todas as cenas A8 com 1/2/4/8 threads nativas, 40/40 só com `rnd57`, e o upstream dá um único resultado em 10 execuções.
- **`mt_rnd3` (A8, JIT, 2+ threads) é não determinístico no próprio upstream.** Com o `context_dump` corrigido (`CONTEXT_DUMP_SET=mt CONTEXT_DUMP_JIT=1`), foram 2 resultados distintos em 10 execuções com 2 threads e 8 em 10 com 4 threads.
  - O port dá **o mesmo conjunto de resultados**, nos modos A e B.
  - Os pipelines de referência são determinísticos.
  - A causa exata no pipeline JIT do upstream não foi isolada: sondas sintéticas de SrcCopy analítico A8 nas bordas e na fronteira de bandas não reproduziram. A cena segue excluída, com a medida documentada no teste.
- **Auditoria de alocação** (`tool/audit_blend2d_mt_alloc.dart`):
  - Os contadores de alocação do VM service são cumulativos e **do grupo de isolates**: todos os isolates devolvem o mesmo valor, e o `reset` não zera `instancesAccumulated` neste SDK. As linhas do `--verbose_gc` também são atribuídas ao grupo (`main`). Não dá para separar os workers do produtor. Por isso a ferramenta mede a diferença do perfil do grupo antes/depois de cada flush (JIT) e, no modo `gc`, as coletas e pausas de execuções AOT (`DART_VM_OPTIONS=--verbose_gc`).
  - **Fase de bandas Dart (modo A)**: sem alocação em regime. Os pools de `AnalyticActiveEdge` e `WorkData` ficam constantes de lote para lote (contagens idênticas em 4 lotes seguidos, com 1 e 4 threads).
  - **Fase de jobs**: aloca por job. JIT por job:
    - paths ≈ 17 objetos (quase todos `Pointer`/`_Mint` de boxing do JIT nos acessores de memória nativa, mais uma view por job);
    - strokes ≈ 50 (o `PathStroker` e seus objetos auxiliares, `_Double`);
    - texto ≈ 60 (shaping: `BLGlyphMappingState`, `Utf8Reader`, `BLBitArray`, `BLMatrix2D`, iteradores).
  - Foram removidos o closure por job do processador e a entrada de `Expando` por job de texto. O resto está no código compartilhado com o contexto síncrono (stroker, fontes, `StateAccessor` que devolve matrizes novas) e fica como pendência.
  - **Pausas de GC (AOT, M4, 10240 comandos por lote, regime)**:
    - retângulos, paths e strokes: menos de 1 coleta por lote, quase todas vindas da gravação;
    - texto: ~7,5 scavenges por lote, com 1,6–3 ms de pausa por lote de 66–233 ms (1–3% do tempo; a mais longa, ~6 ms).
- `isb`, W^X e lotes em pipeline: o produtor pode compilar pipelines novos enquanto as threads nativas executam outros (permissão por thread no Apple Silicon, `isb` ao pegar trabalho). Nenhuma falha observada.

### 15.4 Desempenho

`tool/bench_blend2d_context.dart` (AOT) × `tool/upstream_blend2d/context_bench.cpp` (`jit threads=N size=S`), M4 (10 núcleos), 512×512 PRGB32, 20 000 chamadas (2 000 de texto), melhor de 2 execuções. A máquina estava **com carga de outros processos** (outros agentes compilando e testando): os números oscilam de 10 a 30% e a escala do upstream com 8 threads aparece abaixo da da §14.5. A mesma ferramenta, com `backend=native|hybrid` e `pipelined`, produz as linhas do port. Chamadas por segundo e, entre parênteses, o ganho sobre `t = 0` do mesmo lado (upstream `t = 0` ou o contexto síncrono do port).

**Formas de 32 px** (o caso limitado pelo produtor Dart):

| carga | lado | t=0 | t=1 | t=2 | t=4 | t=8 |
|---|---|---:|---:|---:|---:|---:|
| FillRectA solid | upstream | 7 539 701 (1,0×) | 6 981 207 (0,9×) | 10 385 338 (1,4×) | 12 718 941 (1,7×) | 14 580 352 (1,9×) |
| FillRectA solid | A | 1 220 256 (1,0×) | — | 4 326 195 (3,5×) | 4 861 449 (4,0×) | 5 078 720 (4,2×) |
| FillRectA solid | B1 | 1 220 256 (1,0×) | 4 539 265 (3,7×) | 5 959 476 (4,9×) | 7 399 186 (6,1×) | 7 476 636 (6,1×) |
| FillRectA solid | B2 | 1 220 256 (1,0×) | — | 5 968 368 (4,9×) | 7 112 376 (5,8×) | 7 619 048 (6,2×) |
| FillRectA solid | B3 | 1 220 256 (1,0×) | 5 428 882 (4,4×) | 8 038 585 (6,6×) | 8 080 808 (6,6×) | 9 337 068 (7,7×) |
| FillRectU linear | upstream | 1 514 659 (1,0×) | 1 499 869 (1,0×) | 2 496 061 (1,6×) | 3 734 595 (2,5×) | 5 659 442 (3,7×) |
| FillRectU linear | B1 | 371 644 (1,0×) | 1 336 630 (3,6×) | 2 250 478 (6,1×) | 2 258 356 (6,1×) | 2 221 729 (6,0×) |
| FillRectU linear | B2 | 371 644 (1,0×) | — | 1 847 746 (5,0×) | 2 511 301 (6,8×) | 3 241 491 (8,7×) |
| FillRectU linear | B3 | 371 644 (1,0×) | 1 351 443 (3,6×) | 2 339 729 (6,3×) | 2 738 976 (7,4×) | 3 454 231 (9,3×) |
| FillPolygon solid | upstream | 1 054 012 (1,0×) | 1 018 637 (1,0×) | 1 805 726 (1,7×) | 2 742 074 (2,6×) | 3 571 535 (3,4×) |
| FillPolygon solid | B1 | 335 419 (1,0×) | 724 087 (2,2×) | 1 109 385 (3,3×) | 1 229 181 (3,7×) | 1 405 778 (4,2×) |
| FillPolygon solid | B2 | 335 419 (1,0×) | — | 1 123 596 (3,3×) | 1 183 922 (3,5×) | 1 531 159 (4,6×) |
| FillPolygon solid | B3 | 335 419 (1,0×) | 807 950 (2,4×) | 1 369 582 (4,1×) | 1 341 112 (4,0×) | 1 852 710 (5,5×) |
| FillCircle pattern | upstream | 840 446 (1,0×) | 756 318 (0,9×) | 1 528 862 (1,8×) | 2 202 552 (2,6×) | 2 585 315 (3,1×) |
| FillCircle pattern | B1 | 248 494 (1,0×) | 556 529 (2,2×) | 643 687 (2,6×) | 633 272 (2,5×) | 776 609 (3,1×) |
| FillCircle pattern | B2 | 248 494 (1,0×) | — | 824 368 (3,3×) | 1 287 498 (5,2×) | 1 534 331 (6,2×) |
| FillCircle pattern | B3 | 248 494 (1,0×) | 522 248 (2,1×) | 1 012 761 (4,1×) | 1 031 672 (4,2×) | 1 394 895 (5,6×) |
| StrokeCircle solid | upstream | 372 803 (1,0×) | 302 624 (0,8×) | 619 291 (1,7×) | 1 063 316 (2,9×) | 1 130 851 (3,0×) |
| StrokeCircle solid | A | 126 455 (1,0×) | — | 238 274 (1,9×) | 319 928 (2,5×) | 439 522 (3,5×) |
| StrokeCircle solid | B1 | 126 455 (1,0×) | 189 566 (1,5×) | 220 770 (1,7×) | 215 908 (1,7×) | 232 945 (1,8×) |
| StrokeCircle solid | B2 | 126 455 (1,0×) | — | 299 909 (2,4×) | 476 213 (3,8×) | 548 396 (4,3×) |
| StrokeCircle solid | B3 | 126 455 (1,0×) | 184 831 (1,5×) | 314 401 (2,5×) | 400 064 (3,2×) | 539 898 (4,3×) |
| FillText solid | upstream | 163 339 (1,0×) | 134 123 (0,8×) | 266 975 (1,6×) | 366 127 (2,2×) | 452 907 (2,8×) |
| FillText solid | A | 48 064 (1,0×) | — | 74 121 (1,5×) | 107 204 (2,2×) | 141 423 (2,9×) |
| FillText solid | B1 | 48 064 (1,0×) | 61 080 (1,3×) | 65 017 (1,4×) | 65 083 (1,4×) | 66 487 (1,4×) |
| FillText solid | B2 | 48 064 (1,0×) | — | 103 279 (2,1×) | 116 232 (2,4×) | 135 080 (2,8×) |
| FillText solid | B3 | 48 064 (1,0×) | 59 634 (1,2×) | 106 895 (2,2×) | 114 653 (2,4×) | 162 140 (3,4×) |
| BlitScaled solid | upstream | 93 523 (1,0×) | 92 157 (1,0×) | 173 345 (1,9×) | 304 387 (3,3×) | 397 241 (4,2×) |
| BlitScaled solid | B2 | 75 800 (1,0×) | — | 143 017 (1,9×) | 221 690 (2,9×) | 306 857 (4,0×) |

B3 aqui = jobs da B2 + lotes em pipeline.

**Formas de 128 px, `t = 8`** (as bandas pesam mais; ganho sobre o `t = 0` do mesmo lado):

| carga | upstream | A | B1 | B2 | B3 |
|---|---:|---:|---:|---:|---:|
| FillRectA solid | 1 498 843 (2,9×) | 1 164 212 (3,0×) | 1 536 570 (3,9×) | 1 556 541 (4,0×) | 1 535 627 (3,9×) |
| FillTriangle solid | 1 031 189 (3,0×) | 523 451 (3,5×) | 821 389 (5,5×) | 856 935 (5,8×) | 790 326 (5,3×) |
| FillPolygon solid | 760 365 (3,1×) | 418 017 (3,4×) | 628 951 (5,1×) | 652 571 (5,3×) | 716 384 (5,9×) |
| FillCircle pattern | 582 480 (3,1×) | 327 220 (3,7×) | 343 395 (3,9×) | 482 707 (5,5×) | 486 926 (5,6×) |
| StrokeCircle solid | 487 721 (3,1×) | 223 244 (3,7×) | 154 991 (2,6×) | 352 193 (5,9×) | 344 400 (5,7×) |
| FillText solid | 404 330 (2,7×) | 132 573 (2,9×) | 67 629 (1,5×) | 165 782 (3,6×) | 168 435 (3,7×) |
| BlitScaled solid | 31 979 (4,4×) | 31 470 (4,4×) | 31 862 (4,4×) | 33 690 (4,7×) | 31 431 (4,4×) |

Leitura:

- **Texto agora escala.** Com 8 threads, B1 fica em 1,4–1,5× (o produtor faz o shaping), enquanto B2 chega a 2,8–3,6× e B3 a 3,4–3,7×, igual ou acima do upstream (2,7–2,8×). Em chamadas por segundo, o texto do port com 8 threads fica a 35–41% do upstream; antes ficava a 15%. O limite é o custo do shaping e das arestas em Dart (~25 µs por texto de 12 glifos).
- **Strokes**: B2 tira o stroker do produtor (1,8× → 4,3× com 32 px; 2,6× → 5,9× com 128 px), a 50–72% do upstream.
- **Formas pequenas sem jobs** (retângulos, triângulos): B2 = B1, e B3 dá mais 10–30% sobre B2 com 32 px, porque a gravação de N+1 se sobrepõe às bandas de N. Com 128 px as bandas dominam e B3 não muda nada.
- Por isso `kAuto` escolhe B2 quando há isolates aquecidos. B3 fica opcional (`pipelinedBatches`): usa uma thread a mais (o produtor e `thread_count` threads nativas) e só compensa quando o produtor é o gargalo.
- A diferença restante para o upstream com formas de 32 px está no produtor Dart: o contexto síncrono do port faz 16–30% das chamadas por segundo do upstream (`t = 0`). Reduzir o custo por chamada é trabalho de outra frente (despacho do `BLContext`).

### 15.5 Pendências

- Alocações por job no código compartilhado: o stroker, o shaping e o `StateAccessor.finalTransformFixed()`, que devolve uma `BLMatrix2D` nova.
- Atribuição das coletas por isolate: os contadores do VM service e o `--verbose_gc` são do grupo.
- Causa exata da não determinação do `mt_rnd3` A8 no JIT do upstream.
- Jobs da B2 sobrepostos às bandas do lote anterior (B2 + B3 com fatias duplas para os isolates).
- Matcher SIMD do `process_band`, bandas por FAA global e dados MT JIT de x86-64.
