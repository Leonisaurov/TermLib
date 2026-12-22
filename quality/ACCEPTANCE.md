# Acceptance matrix and publication report (Q3)

Independent acceptance of the future integrated alpha candidate of TermLib,
LuaMake, LuaNC and Interop. This report decides **per component**: a documented
limitation of an experimental extension is not an automatic blocker of the
others.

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
