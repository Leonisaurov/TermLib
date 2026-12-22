# Acceptance matrix and publication report (Q5)

Independent acceptance of the future integrated alpha candidate of TermLib,
LuaMake, LuaNC and Interop. This report decides **per component**: a documented
limitation of an experimental extension is not an automatic blocker of the
others. The Q4 report below is kept as the historical baseline.

A green CI of another agent is a **candidate signal, never an acceptance**.

## Q5 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | `ba5151c` (round start `0dd50cd`) | pinned candidate (this branch) |
| TermLib / LuaMake (G13) | `53d9671` | pinned candidate, unchanged from Q4 |
| LuaNC | `ff212b4` | pinned candidate: the last green checkpoint |
| Interop | `9e300d8` | pinned candidate: the last green checkpoint |

Tips observed at Q5.0 are **not** pinned: LuaNC `3f243c7` (its `luanc` run is red:
native differential gcc/clang, macOS, ASan/UBSan with a `12_closures` line 20
mismatch `true\tnil` vs `true`, cross aarch64) and Interop `f618c79` (its
`luanc-interop` run is red: QA-033 ASan heap-use-after-free, QA-034 missing
executable bit; `matrix` red on Bionic). A revision whose own CI is red is not a
checkpoint.

Per-campaign Interop pin: the interop campaign's pin file names the last green
checkpoint `9e300d8`; the standard/g11/deep pin files still name `8629874`, the
mission's candidate, and their provenance records it. No interop test runs in
those profiles - the value is recorded, not executed.

## Q5 evidence

| Check | Run | Outcome |
| --- | --- | --- |
| standard workflow at the Q4 checkpoint | 50985210979 at `0dd50cd` | gate rejects only the official `utf8` (QA-029); the XPASS entries are QA-003 |
| Studio, minimal job (mirrors the owner's matrix job) | 50987795827 | **3/3 attempts pass** (exit 0), 2m33s |
| Studio in the g11 job (Q4) | 50967041295 | 3/3 attempts fail only the completion-popup header |

## Q5.1 Studio (QA-021)

The same commit `53d9671`, the same test, the same pinned lua-language-server
3.19.4, clangd and runner image give opposite results depending on the job:

- **Minimal job** (`studio-e2e`, run 50987795827): gh-actions-lua 5.4, luals,
  clangd, a real git checkout of the pinned commit, nothing else - 3/3 pass.
- **Long g11 job** (runs 50964079619, 50967041295): after the PTY suites,
  terminals, soaks and audits - 3/3 fail on `FAIL completion dialog opened`
  (`'Completion (' never appeared in 15.0s`), while the completion still
  inserts text and every other check passes.

So reception and insertion are functional; the failing part is the harness's
fixed-time capture of the popup header, which depends on the surrounding job
(most plausibly latency of the language server or of the UI under the state the
earlier steps leave). The two experiments differ in many factors, so a Studio
UI race under load is **not excluded**: the failure is environment-dependent,
the exact interfering factor is not identified, and it is not proven to be
purely visual. Classification: **documented limitation with an open question
for the Studio owner**; the regression test is kept (`q5-evidence/`
`studio-minimal-50987795827.txt` for the passing job).

## Q5.2 Launcher and distribution (QA-020)

Not revalidated: the product tip is still `53d9671` and no launcher fix is
published there. QA-028 and QA-030 stay mandatory tests (both corrected in Q4):
a regression reopens them as NEW. The native contract's four modalities pass;
the launcher probe of a binary target still invokes an interpreter (QA-020).

## Q5.3 LuaNC

No consolidated checkpoint exists: the tip's own CI is red (see Q5 pins). The
tip also carries static fixes that are **not accepted without executed
evidence**:

- `6c3e376`: `utf8.char` now sizes its buffer (QA-029 candidate fix) and
  `load` environments are chunk-local (QA-025 candidate fix).
- QA-031 (`buf_add` null `memcpy`) and QA-032 (`ipairs` counter overflow) are
  still present statically in the source at `3f243c7` (read with `git show`;
  the lab did not execute that tip).

QA-003, QA-023, QA-025 and QA-026 stay open. LuaNC is not approved: it has an
unexpected abort (QA-029), unresolved sanitizer evidence at its own tip, and
QA-033 (heap-use-after-free) observed in the Interop tree.

## Q5.4 Interop and LOVE Native

- **Interop SDK** stays approved in its own scope from the Q4 run at `9e300d8`.
- The Interop tip `f618c79` is not a checkpoint: QA-034 (the LOVE build script
  committed `100644`, exit 126 in the owner's CI) and QA-033 (ASan
  heap-use-after-free in `lnc_hashvalue` under the lume suite) are its own CI's
  evidence (`q5-evidence/interop-tip-f618c79.txt`). I5 is not consolidated.
- **LOVE Native** remains not executable in this lab: three runs (two with
  pinned log excerpts) build the authentic engine and open a window titled
  `Untitled` that never runs the game's `main.lua`, while the owner's job is
  green at `9e300d8`. The cause is not attributed. The independent LuaMake
  LÖVE walkthrough (init, build, run, package, `5049515`) cannot be verified
  until I5 is consolidated.

## Q5.5 Definitive acceptance of the conventional alpha

| Component | Verdict | Reason |
| --- | --- | --- |
| TermLib conventional | **APROBAR** | TermLib suite and PTY audit (`hello`, `studio`) green in the Q5 standard run; real terminals and bounded soaks green in the Q4 g11 run at the same pin (50964079619), cited as such |
| LuaMake conventional | **APROBAR** | four contract modalities 22/22 (Q4 g11 run 50967041295) and the Xmake 3.1.3 differential green (Q4 deep run 50964558638), same pin; the Q5 standard run skips xmake (deep only) |
| Studio | **APROBAR CON CONDICIONES** | QA-021 is documented as a limitation (popup assertion context-dependent; functionality works), but the owner should confirm the timing and it must appear in the release notes |
| **Overall conventional alpha** (TermLib + LuaMake + Studio) | **APROBAR CON CONDICIONES** | the only condition is QA-021's documentation and the Studio owner's confirmation; no blocking defect is known in the conventional scope |

**Must be met before publishing**: record QA-021 in the release notes and keep
its regression test; the Studio owner confirms whether the assertion's timing
(the interfering step) is fixed or accepted.

**Documented non-blocking limitations**: QA-021 (context-dependent popup
assertion; 3/3 pass in the minimal job, 3/3 fail in the g11 job).
**Kept out of the alpha claim (experimental, not approved)**: LuaNC (QA-029,
QA-031, QA-032, QA-033, QA-003, QA-023, QA-025, QA-026), the native launcher
(QA-020), LOVE Native (not executable here), and the Interop SDK is approved
only in its own scope. None of them is presented as supported.

---

# Q4 report (historical)

Independent acceptance of the future integrated alpha candidate of TermLib,
LuaMake, LuaNC and Interop. This report decides **per component**: a documented
limitation of an experimental extension is not an automatic blocker of the
others.

A green CI of another agent is a **candidate signal, never an acceptance**:
every verdict below comes from this lab's own pinned campaign.

## Q4 pins

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | campaigns at `33568fe`, `16b5742`, `4320e3d`; triage and report on this branch (`725949b` onwards) | pinned candidate (this branch) |
| TermLib / LuaMake (G13 successor) | `53d96714b2469cd5462ae7ac377f85936393f94e` | pinned candidate |
| LuaNC (G8) | `ff212b4621ae4ce1ecae8354635e83d2c57fbc2a` | pinned candidate (`luanc` + `matrix` CI green) |
| Interop | `8629874` in the standard/g11/deep campaigns; `9e300d8` in the interop campaign | pinned candidate (`9e300d8` is the first fully green `luanc-interop` checkpoint, run 50963497801) |
| Historical baseline (Q3) | product `f2c28b7`, LuaNC `b712999`, Interop `83f0636` | historical, never overwritten |
| Historical baseline (Q2) | product `5019548`, LuaNC `84983ea`, Interop `8082131` | historical, never overwritten |

The mission named Interop `8629874`; its `luanc-interop` workflow was cancelled by
later pushes (its matrix was green), so the interop campaign used `9e300d8`, two
commits later (a test and a docs commit), whose run is green in every job. The
other campaigns of the round ran with `8629874`, as their provenance records.

At the G13 successor the product's `matrix` and `G10 integration` runs are green,
but its `luanc` pull-request run 50955447164 failed one job: *TermLib applications
(PTY, native vs reference)*, Notes visual equivalence (reference-only text). The
lab's `luanc-pty-notes` passed at the same pin, so that failure did not reproduce.

## Q4 evidence (every run pins its commits in its provenance)

| Campaign | Run | Lab | TermLib | LuaNC | Interop | Outcome |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 50964060392 | `33568fe` | `53d9671` | `ff212b4` | `8629874` | gate rejects: QA-029 official `utf8`; QA-028 XPASS triaged and promoted |
| g11 | 50964079619 | `33568fe` | `53d9671` | `ff212b4` | `8629874` | native distribution green; contract 22/22 x4; launcher probe fails; Studio E2E fails; official `utf8` |
| g11 repeated Studio | 50967041295 | `16b5742` | `53d9671` | `ff212b4` | `8629874` | Studio 3/3 attempts fail only the completion popup header; distribution green; launcher probe fails |
| deep/all (strict + dynamic) | 50964558638 | `33568fe` | `53d9671` | `ff212b4` | `8629874` | strict 6 pass/5 skip/19 known/1 NEW; dynamic 7/5/18/1; QA-003 150/150; Studio PTY fails, five apps pass; fuzz, benchmarks and audits green |
| interop | 50970724891 | `b6d21a6` | `53d9671` | `ff212b4` | `9e300d8` | Interop SDK suite, artifact audit and regressions exit 0; LOVE Native job fails at L1 |
| deep with sanitizers | 50972873895 | `4320e3d` | `53d9671` | `ff212b4` | `8629874` | UBSan names the QA-029 overflow (`lib_utf8_char`, `char buf[8]`), plus QA-031 (`pm`) and QA-032 (`nextvar`) |

## Q4.1 priority findings

| Finding | Q4 status | Evidence |
| --- | --- | --- |
| QA-028 `ipairs`/`__index` | **CORRECTED** (`84fa711`) | repro O0/O1/O2 and `14_tables` all levels; promoted to mandatory |
| QA-030 relocated distribution | **CORRECTED** | distribution lifecycle green; `d7f9de0`: the test had deleted a live runtime file, the identity check was right |
| QA-020 native contract | **PARTIAL** | four modalities 22/22 with interpreters masked (`ab492ba`); the launcher probe still invokes an interpreter (exit 99) |
| QA-021 Studio completion dialog | **INCIERTO** | 3/3 synchronized lab attempts fail only the popup header assertion while completion inserts text; the product matrix and 10x jobs are green at the same commit |
| QA-029 official `utf8` | **CONFIRMED open** (critical), site named | stack smash, signal 6, in strict and Native Dynamic; UBSan run 50972873895: `lib_utf8_char` writes past `char buf[8]` (`luanc_lib.c:2200`) |
| QA-025 loaded chunk env | **CONFIRMED open** | Native Dynamic corpus `dyn_06_references`: `reassign false false` |
| QA-003 `coroutine.wrap` | **intermittent** | 3 levels x 50 repeats all OK in the deep campaign (`reports/repro-qa003-50964558638.json`), while another standard run failed `06_coroutines` at three levels: rate not zero, stays baselined |
| QA-023 `closure` timeout | **CONFIRMED open** | TIMEOUT in both modes (120 s) |
| QA-026 native Studio PTY | **CONFIRMED open** | `luanc-pty-studio` exit 1; notes, files, monitor, dbexplorer, logviewer pass |

## Q4.3 runtime compatibility (DYNABI 4)

`ff212b4` bumps the Native Dynamic ABI to `luanc-dynamic-4` (a `lnc_state` layout
change). The commit states the intent: a module built before the change is
refused by the runtime signature check. That is a design statement from the
commit (`ff212b4`), not something the lab staged and observed.

- Every campaign materializes **source snapshots** (`setup.sh` = `git archive`
  of a published commit) and every CI run starts on a fresh runner workspace.
  `setup.sh` does not clear a reused directory (`mkdir -p` + extract), so a
  local `.work` directory reused across runs is not a snapshot guarantee; the
  CI runs are. No committed shared object exists in the pinned trees, and the
  only ELF files are three fixtures of the examples/tests
  (`q4-evidence/dynabi-tree.txt`: the rust-c example's `.o` and `app`, and
  `compiler/tests/manifests/app/manifest_app`); every campaign program is
  built through `luanc.lua` from the materialized sources.
- Within a run, a host and the modules it loads are built from the same pinned
  tree; the native distribution test is the front where an installed host and
  its installed modules meet, and its lifecycle is green at `53d9671`.
- Differential corpus at `ff212b4`: strict 0 NEW (the QA-028 area promoted
  after passing); Native Dynamic 2 NEW in the run, triaged afterwards into
  `quality/baseline-dynamic.txt` (commit `725949b`): `dyn_06_references` =
  QA-025 and `dyn_02_load_error` = chunk-name diagnostic difference. The run
  report itself lists them as NEW; the reclassification is later.
- Official matrix both modes: the strict mode is identical to Q3 (6 pass,
  5 skip, 19 known, 1 NEW); the dynamic mode has the same complete-pass count
  (7) and its NEW count fell from 10 to 1 because the Q3 dynamic NEWs were
  triaged into `oracle/baseline-dynamic.txt` - the remaining NEW is `utf8`
  (QA-029) in both modes.
- Sanitizers: the product's own ASan/UBSan jobs are green at `ff212b4` (owner
  CI), and the lab's sanitized official run (50972873895) executed
  `utf8`, `strings`, `pm` and `nextvar`: UBSan reports the QA-029 overflow in
  `lib_utf8_char`, a null-destination `memcpy` in `buf_add` (QA-031, `pm`) and
  the `ipairs` counter overflow (QA-032, `nextvar`); `strings` stops at its
  known missing-stdlib line. UBSan halts at the first error, so ASan did not
  get to add a second report at those sites.

## Q4.4 Interop and LOVE Native

- **Interop SDK**: approved for its own declared scope at `9e300d8` - the SDK
  suite, artifact audit and regression suite exit 0 in run 50970724891.
- **LOVE Native**: the owner's checkpoint at `9e300d8` is green including the
  LOVE job, but this lab cannot execute L1: two runs with pinned log excerpts
  (`50946146676` at `83f0636`, `50970724891` at `9e300d8`; a third,
  `50943470766`, is recorded in the Q3 report) build the authentic engine,
  open a window titled `Untitled` (800x600) and never run the game's
  `main.lua`, so the search for a `LOVE Native` window times out
  (`quality/reports/q4-evidence/love-l1-*.txt`). The logged AOT registry lines
  of the fixture block match the owner's (same module keys, hashes and source
  sizes in the first block; the full registry is not compared), and both
  workflows use the same engine commit, patch, dependency list and script. The
  cause is **not attributed**: a harness/environment difference and a
  load-dependent race in the product are both possible, and the lab cannot
  confirm L1/L2 independently. Owner runs: green at `b8cbc2f`, then at
  `cbb669a` the game ran and failed on input timing (`moves=2`).

## Q4 verdicts

| Component | Verdict | Reason |
| --- | --- | --- |
| TermLib conventional (library, apps) | **APROBAR CON CONDICIONES** | TermLib suite, PTY audit (`hello`, `studio`), real terminals and soaks green; the six applications' PTY runs in the lab are the native LuaNC builds (only Studio fails, QA-026). Condition: QA-021 completion-popup assertion is INCIERTO |
| Studio | **APROBAR CON CONDICIONES** | the E2E is red only on the completion-popup header in 3/3 attempts (51 PASS lines, one FAIL each: `q4-evidence/studio-e2e-50967041295.txt`); the native Studio PTY is QA-026, under LuaNC |
| LuaMake conventional | **APROBAR** | the four contract modalities report 22/22 (`q4-evidence/native-contract-50967041295.txt`) and the Xmake differential (v3.1.3, pinned in `quality.yml`) is green; the contract step's only red is the launcher probe (QA-020, judged separately) |
| LuaMake native launcher | **RECHAZAR** | QA-020 partial: a binary target's launcher invokes an interpreter when none is available |
| TermLib Native distribution | **APROBAR** | QA-030 corrected: install, upgrade, rollback, relocation, use without an interpreter, uninstall |
| LuaNC experimental | **RECHAZAR** | QA-029 (critical crash in both modes), QA-025, QA-026, QA-023, QA-003, QA-031/032 (UB, low); only 6-7 of 32 official files fully pass |
| Interop SDK experimental | **APROBAR** (its own declared scope) | suite, artifact audit and regressions green at the green checkpoint |
| LOVE Native experimental | **NO APROBADO como experimental** | the lab could not execute L1 (harness-side, deterministic); the owner's green checkpoint is not independently confirmed |
| **Overall first alpha** (TermLib + LuaMake + Studio, conventional runtime) | **APROBAR CON CONDICIONES** | condition: QA-021 must be resolved or accepted as a known Studio limitation; the native and experimental extensions (LuaNC, native distribution apps, Interop, LOVE) stay out of the alpha claim |

---

# Q3 report (historical baseline)

## Pins of this campaign

| Component | Commit | Category |
| --- | --- | --- |
| Quality Lab | `18b1655` | pinned candidate (this branch) |
| TermLib / LuaMake (G13) | `f2c28b7893939cefe6c31fc1ada6451ceb8f27b9` | pinned candidate |
| LuaNC | `b71299936825ccdf6e57601f5dda2f2bd5e732bc` | exploratory (no post-G7 green CI) |
| Interop | `83f0636f4592d6ad40848821be25056ec1e528bd` | pinned candidate (I4) |
| Historical baseline (Q2) | product `5019548`, LuaNC `84983ea`, Interop `8082131` | historical, never overwritten |

The LuaNC pin is the tip at reconciliation, not a consolidated checkpoint: the
last fully green `luanc` CI is G7 `beba6cf`. A result at the tip is
**exploratory progress** until LuaNC publishes a green checkpoint; it is never
reported as "test passed" because a later stage was reached.

## Criteria per component

Scale for every criterion: PASS (executed, expected result), FAIL (executed,
wrong result), OPEN (a registered finding, with its QA id), NOT EXECUTED
(never counted as a pass).

### Declared scope of each component (from its own documentation)

| Component | Declared scope | Alpha relevance |
| --- | --- | --- |
| TermLib | TUI framework and widget set, pure Lua, POSIX/plain-text/headless backends, Lua 5.1-5.5 + LuaJIT | shipping core |
| LuaMake | `xmake.lua`-compatible build tool, package manager with lockfiles and SHA-256 integrity, native C/C++ builds | shipping core |
| TermLib Studio | demo IDE built on TermLib's public API and LuaMake | shipping demo |
| LuaNC | experimental native compiler; strict AOT contract and Native Dynamic; Linux x86-64 primary; documented gaps (`package.loadlib` L-007, searchers L-020, debug library) | experimental |
| Interop SDK | experimental C API compatibility layer; runtime extension guarded by `LNC_INTEROP`; LuaFileSystem, LPeg, LuaSocket | experimental |
| LOVE Native | experimental, opt-in; L1/L2 games through the authentic engine; thread APIs are L3/L4 work | experimental |

### TermLib conventional (the library and the six applications)

Scope that ships: `src/`, `apps/`, the TermLib suite and the applications on
PUC Lua 5.4.

- TermLib suite green on the pinned product tree.
- PTY audit of the six applications: start screen, keys after expired reads,
  resize, quit, exit code, termios, no surviving process.
- Studio end-to-end (real PTY, pinned lua-language-server).
- Real terminals (tmux, kitty, foot), bounded soaks.
- No NEW corpus finding on the product tree with the reference interpreter.

### LuaMake (conventional and native)

- The TermLib suite includes the LuaMake tests (resolver included).
- Four-modality contract against a native LuaMake: conventional, native,
  masked interpreters, package app/modules.
- Dependency resolution and lockfiles; incremental build; Xmake 3.1.3
  differential.
- Native distribution: install, upgrade with rollback, relocation, use with
  every interpreter masked, uninstall.

### LuaNC experimental (compiler and runtime)

- Official Lua 5.4.9 suite, adapted, per mode (strict AOT and Native Dynamic),
  with every file classified: complete pass, partial execution, known, new,
  justified exclusion, timeout, strict-AOT incompatible.
- Differential corpus at -O0/-O1/-O2 + GC stress: no NEW failure.
- The 27 registered findings re-executed; a finding is corrected only when its
  regression runs and shows the expected result.
- Native artifact audit (AOT vs Native Dynamic), security audit.
- No crash, sanitizer report or unexpected abort in any campaign.

### TermLib Native (the native distribution and the native applications)

- Native artifact is a toolchain: restore, relocate, use without an
  interpreter, uninstall.
- Six applications compiled by LuaNC pass their PTY scenarios.
- Studio native and Studio E2E.

### Interop SDK

- SDK suite: LuaFileSystem (own suite), LPeg (own suite, up to its documented
  register limit), LuaSocket, declarative bindings, C++ module, host embedding
  with two independent states, native package format with corruption
  detection.
- Artifact audit: no Lua interpreter, no PUC/LuaJIT VM symbols, no bytecode,
  AOT functions are machine code.
- No regression in the compiler suite.

### LOVE Native (experimental, opt-in)

- Authentic LÖVE 11.5 engine built against the SDK from a pinned source.
- L1: window, rendering, input, update, clean exit; L2: images, quads, fonts,
  canvas, shader, camera, audio, physics, mouse, resize, persistence, with
  conventional LÖVE as reference.
- Native audit, AOT manifest determinism, portable package runs from its own
  directory.
- Multithreading: only when available and documented.
- A limitation of this extension is classified as experimental, never as a
  TermLib/LuaMake blocker.

### Official-suite categories (Q3.3)

Each file is classified per mode from its own report (`run_official.lua`), and
the two modes are merged by `official_matrix.lua`:

- **complete pass**: `PASS` in the mode.
- **partial execution**: the program ran and stopped at a failing line
  (recorded with its line).
- **known failure**: `KNOWN` with an unchanged cause signature (`fail:pm:193`,
  `module:bit32`, `timeout`, ...).
- **new failure**: `NEW` - unlisted or a changed signature.
- **justified exclusion**: `EXCLUDED` (`heavy`, resource-limit file, run on
  demand) or `SKIP` (the oracle itself cannot run the file on this host -
  environment, never a LuaNC result).
- **timeout**: `TIMEOUT`.
- **strict-AOT incompatible**: strict mode fails at the dynamic-loading
  contract boundary (category `aot-contract`), or strict fails while dynamic
  passes. Not a pass in either case.

## Known limitations that are not automatic blockers

Documented by the component itself; they are classified as *documented
limitation* or *experimental incompatibility*, not as alpha-blocking defects of
the shipping product. They still appear in the component's own verdict.

- **LuaNC**: `package.loadlib` needs the Interop SDK (L-007/L-020);
  `package.searchers` is not customizable (L-020); the debug library is
  `getinfo`/`traceback` only (L-011); strict AOT refuses run-time chunks by
  contract; dynamic C loading is Linux-only.
- **Interop / LOVE Native**: `love.thread` APIs are L3/L4 work (thread states
  can run compiled code, the thread APIs are not implemented);
  continuations run to completion without resumption; run-time compilation is
  rejected in strict mode.
- **TermLib**: none declared. Any failure here is a blocker candidate.

## Impact classes

- **alpha-blocking**: breaks the declared core scope of a shipping component.
- **new regression**: a corrected or passing case fails again at a pinned
  candidate.
- **documented limitation**: recorded by the product (L-xxx or a limitation
  entry) and not a silent gap.
- **experimental incompatibility**: only reachable through an opt-in
  experimental extension.
- **infrastructure**: the failure is in the CI environment or job wiring, not
  in the product; proved by a passing independent execution of the same check.

## Results

Filled by the Q3 campaigns: `quality-standard-*`, `quality-all-4`,
`quality-g11-4`, `quality-interop-2` (run ids in the evidence table below).

### Q3.1 revalidation plan of the 27 findings

| Finding | Severity | Revalidation channel | Owner |
| --- | --- | --- | --- |
| QA-001..017, QA-022, QA-024 | mixed | `repro-standard.json` (19 minimal cases, every level) + differential corpus | LuaNC agent |
| QA-003 | high | `repro-qa003.json` (50 runs per level; flake rate, never averaged) | LuaNC agent |
| QA-018 | critical | every campaign compiles the runtime |
| QA-019 | high | TermLib suite on the g11 product tree | TermLib/LuaMake agent |
| QA-020 | high | `g11-native-contract` (four modalities, masked interpreters) | TermLib/LuaMake agent |
| QA-021 | medium | `g11-studio-e2e` (real PTY, lua-language-server 3.19.4) | TermLib/Studio agent |
| QA-023 | high | official `closure.lua` in `official-standard`/`official-all-*` | LuaNC agent |
| QA-025 | high | `corpus-dynamic.json` (Native Dynamic corpus) | LuaNC agent |
| QA-026 | medium | `luanc-pty-studio` (deep PTY suite) | LuaNC agent |
| QA-027 | medium | corpus `04_meta` (`le.fallback`) | LuaNC agent |

A finding is CORRECTED only when its regression executes and shows the
expected result; an absent case or an unexecuted campaign is never a fix.

### Revalidation result at the pinned candidate

LuaNC `b712999`, product `f2c28b7` (standard run 50938705768 and deep run
50945051368):

- **Corrected with an executed regression**: QA-004, QA-007, QA-022, QA-027
  (repro or corpus, every level) and QA-019 (TermLib suite at `f2c28b7`).
  They are now mandatory: a failure is NEW again.
- **Intermittent, still open**: QA-003. 150/150 runs passed in the deep
  campaign, yet the same revision failed at -O1/-O2/GC-stress in another
  campaign: the rate is not zero and one green run is not a fix.
- **Still open at `b712999`**: QA-023 (`closure.lua` exceeds 120 s in both
  modes), QA-025 (`dyn_06_references`), QA-026 (native Studio PTY),
  **QA-028** (`ipairs` ignores `__index`) and **QA-029** (official
  `utf8.lua` aborts with a stack smash).
- **Product**: QA-020 re-confirmed, **QA-030** registered (relocated native
  distribution), QA-021 partial (`completion dialog` only; diagnostics and
  the rest pass with `.git`+`clangd`; the product's 10x job is green).

## Evidence (every run pins its commits in its provenance)

| Campaign | Run | Lab | TermLib | LuaNC | Interop | Outcome |
| --- | --- | --- | --- | --- | --- | --- |
| standard | 50938705768 | `208f6f5` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: 2 NEW official (`strings` boundary, `utf8` crash) |
| g11 | 50938239609 | `18b1655` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-020, QA-030, QA-021 |
| all (strict + dynamic) | 50938238679 | `18b1655` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: official NEW (strict 2, dynamic 4), QA-026 |
| interop | 50941138125 | `b3367c9` | `f2c28b7` | `b712999` | `83f0636` | Interop SDK green; LOVE job failed |
| standard | 50941121718 | `b3367c9` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-028 NEW, QA-003 flake, 2 official |
| standard | 50943459889 | `7e9d70c` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: 2 NEW official only |
| interop | 50943470766 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | Interop SDK green; LOVE L1 failed |
| g11 | 50945128586 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-020, QA-030, QA-021, QA-029 |
| all (strict + dynamic) | 50945051368 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | gate rejects: QA-029 (strict), dynamic NEWs triaged, QA-026 |
| interop | quality-interop-5 | `017155c` | `f2c28b7` | `b712999` | `83f0636` | LOVE Native repeat: same L1 window failure |

Every gate rejection above is a product or suite result; the audits (native,
security, LuaMake), PTY audit, fuzz (200 valid + 50 invalid, 0 failed),
benchmarks and LuaNC PTY suite (five of six applications) are green in the
deep run 50938238679 / 50945051368, and the TermLib suite is 723/723.

### Official Lua 5.4.9 matrix (Q3.3)

Full matrix generated by `official_matrix.lua` and committed as
`reports/OFFICIAL_MATRIX.md` (run 50945051368; strict and dynamic of the same
pin; `LUANC_BIN` pinned so dynamic mode really compiles its chunks):

| Mode | Files | Complete pass | SKIP (environment) | Excluded | Known | NEW |
| --- | --- | --- | --- | --- | --- | --- |
| strict AOT | 32 | 6 | 5 | 1 (`heavy`) | 19 | 1 (`utf8`, QA-029) |
| Native Dynamic | 32 | 7 | 5 | 1 (`heavy`) | 9 | 10 (triaged in `baseline-dynamic.txt`) |

- **Strict AOT**: 3 files stop at the contract boundary (`constructs`,
  `math`, `verybig`), 1 timeout (`closure`, QA-023), 18 run and fail at a
  line, 6 complete, 5 skipped by the oracle itself, `heavy` excluded on
  purpose (it exhausted a runner: exit 143).
- **Native Dynamic**: `bitwise` passes fully (strict-AOT incompatible), and
  it has its own failures: `math` and `strings` fail *earlier* than in strict
  mode, `constructs` and `gc` hit the 120 s timeout (possibly the per-chunk
  compiler cost, still a failing class), `verybig` hits the register limit.
  The two-mode comparison is the honest measure: dynamic is not "strict plus
  more passes".
- `utf8.lua` crashes in both modes: QA-029.

### Component verdicts (Q3.6/Q3.7)

| Component | Verdict | Reason |
| --- | --- | --- |
| TermLib conventional (library, six apps, Studio) | **APROBAR CON CONDICIONES** | suite 723/723, PTY 12/12, real terminals, soaks; condition: QA-021's completion-dialog check is INCIERTO (lab fails it once, the product's 10x job is green) |
| LuaMake conventional | **APROBAR** | resolver and package tests in the TermLib suite, Xmake 3.1.3 differential green |
| LuaMake native contract | **RECHAZAR** | QA-020: the masked-interpreter modality cannot find `luanc_rt.h` and the launcher probe exits 127 - "no interpreter after bootstrap" is not proven |
| TermLib Native distribution | **RECHAZAR** | QA-030: a relocated prefix refuses its own modules |
| LuaNC experimental | **RECHAZAR** | QA-029 (critical crash), QA-028, QA-025, QA-026, QA-023, QA-003; official suite far from complete (6-7 of 32 files fully pass) |
| Interop SDK experimental | **APROBAR** (its own declared scope) | SDK suite 19/19, artifact audit, compiler suite 94/94; LÖVE Native is judged separately |
| LOVE Native experimental | **RECHAZAR como experimental** (lab could not execute it; the owner's CI is green) | two independent runs (`quality-interop-4`, `quality-interop-5`) built the authentic engine and opened its window, but the game never reached `love.load` (title never set; empty game output), so L1/L2 were never executed here. The SDK compiling is not a LÖVE validation; the owner's own CI is the only green record. Multithreading is documented as L3/L4 work and is not claimed. |

**Overall for the first alpha (TermLib + LuaMake + Studio, conventional
runtime): APROBAR CON CONDICIONES.** The conditions are QA-021's remaining
check and keeping the experimental native extensions (LuaNC, native
distribution, Interop, LOVE Native) out of the alpha claim until their own
verdicts change.
