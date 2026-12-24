# HANDOFF G14 - consolidated integration, product maturity, coordinated fronts

> **Historical G14 handoff.** The subsequent Product Engineering integration
> (merge `0653e01`, packaging fix `3e18505`) is recorded in
> [HANDOFF_INTEGRATION.md](HANDOFF_INTEGRATION.md),
> [INTEGRATION_LEDGER.md](INTEGRATION_LEDGER.md) and
> [RELEASE_READINESS.md](RELEASE_READINESS.md). This file and its Q9/Q11
> historical evidence are preserved unchanged.

Branch `integration/g10-luanc`, PR #1. Nothing is merged into `main`, no
release is published, no force-push. This handoff is the resumable summary;
the detailed records are `G13_STATE.md`, `G14_STATE.md` and
`INTEGRATION_LEDGER.md`.

## Current product state

- **Conventional alpha (TermLib + LuaMake + Studio): approved.** Quality Lab
  Q5 (`53d9671`) and Q9 (`2c4f2f8`) accepted the conventional product. At Q9
  the integrated product `2c4f2f8` carried compiler subtree `d560842`
  (`ab920b2` + 3 integration patches) and **DYNABI 4**; Q9 did not test
  `978df44`, DYNABI 5, or DYNABI 6. The integrated compiler later moved
  through the G12 checkpoint `978df44` (DYNABI 5, merged as `4805c45`, own CI
  green but never independently evaluated) to the G12.6 checkpoint `9ba5959`
  (**DYNABI 6**, D-016), merged as `21b013f`; product `5dfe2e7` is the exact
  DYNABI 6 integration checkpoint. Its independent Quality Lab verdict is
  pending/unavailable and does not inherit Q9 acceptance. A later focused
  **Q11** validation at `eb797c0` (product code; docs head `ad5f204`) passed
  its scripted gates and independent LÖVE Linux x86-64 job (runs
  `51597901696`/`51597911609`); Q11 is focused, not full ecosystem
  acceptance, and Q9 remains historical at `2c4f2f8`.
- **Q9 official verdicts at product `2c4f2f8` (Quality Lab `2b18ee9`) are
  preserved unchanged**: Strict LuaNC AOT **RECHAZAR**; Native Dynamic
  **RECHAZAR**; conventional G14 product **ACCEPT** (TermLib conventional
  APROBAR; LuaMake conventional APROBAR; TermLib Native APROBAR); Studio
  **APROBAR CON CONDICIONES** (QA-021); native launcher **RECHAZAR**
  (QA-020); Interop SDK **NO VERIFICADO**; LÖVE Native **RECHAZAR como
  experimental**; conventional alpha APROBAR CON CONDICIONES; integrated
  ecosystem RECHAZAR. Critical reviewer, mode B, round 4: **APPROVE**.
- **Q9 campaigns**: g11 51442144114 and deep 51447124846 at product `2c4f2f8`
  / integrated LuaNC `ab920b2`/subtree `d560842` (DYNABI 4); independent
  LuaNC `b29a86f`/`8c9ed1e` was DYNABI 5 and is not the integrated Q9
  product. Official suite (materialized `ab920b2`): strict 9/32 PASS,
  dynamic 15/32 PASS.
- **Q11 focused validation (Quality Lab, 2026-12-24)**: at product
  `eb797c0` (DYNABI 6, runtime `e15efcb726b4e995`, header
  `ce4f032c1d64eb6c`) all Q11 gates and the Linux x86-64 LÖVE job passed
  (lab pin/workflow `ebbf958`, report `36bd7b5`; runs `51597901696` and
  `51597911609`; report `quality/reports/Q11_FOCUSED_VALIDATION.md`).
  QA-020, QA-021, QA-033 and QA-034 were corrected with executed evidence;
  QA-003, QA-035 and QA-036 stay open; Strict LuaNC AOT/Native Dynamic stay
  RECHAZAR (`errors:46`, `gc:122` unresolved); Q9 verdicts/pins are
  unchanged; Q11 is not full ecosystem acceptance and LÖVE Native remains
  experimental/opt-in.
- **Validated checkpoints**: `465793b` (and `d1a13e0` before it, same code
  except docs and the `test_love` fixture) - every required workflow completed
  success at those heads: G10 integration 51502163337/51489335920, matrix
  51502163309 + 51502169327 / 51489342078 + 51489335919, Quality lab
  51502169272/51489342081, luanc 51502169276/51489342074 (incl. macOS).
- **Compiler convergence**: the standalone LuaNC G12.6 checkpoint `9ba5959`
  (DYNABI 6, D-016) completed `luanc` 51501693144 and `matrix` 51501693145
  green and was merged as `21b013f` (conflict-free; the 3 integration
  patches kept). Product `5dfe2e7` was the DYNABI 6 integration checkpoint
  (G10 integration 51510395940, matrix 51510400289 + 51510395853, Quality
  lab 51510400321 success; luanc 51510400279 all success except a
  runner-cancelled macOS).
- **Interop / LÖVE Native integrated**: I5 checkpoint `9c682b9` (docs tip
  `aa0bc24`, owner CI 51515845512 green 11/11) was migrated in one step
  onto DYNABI 6 and merged (`fd437e8`), fixed for absolute tool paths
  (`066cb34`), completed (`88741fa`), io.popen fallback (`b5d763c`) and Windows host probes + Android prototype (`d5debb0`), require-alias/platform fixes + Studio LOVE E2E (`78933ed`) and concurrent CI fixes merged (`82ce115`), stable window/macOS dylib/toolchain fixes (`6aac559`), Termux stub executable fixes (`8cf8ae4`, `3a282ac`, `ba21510`), reproducible tar modes/cache exclusion (`db1cecd`), macOS ad-hoc codesign + `.luamake` asset exclusion (`fcd15c3`), macOS package diagnostics (`4e1d129` / `804efa6`), sdl2-compat libSDL3 bundling (`a55476f`), -O0 sanitizer CI build (`eb797c0`): LuaMake validation/lifecycle
  (init/check/build/run/package, platform packages, dependency manifests,
  incremental registry), Studio CREATE/configure/check/build/run/package
  palette actions, and Linux/macOS/Windows/ARM64 lifecycle jobs. Integrated
  runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`
  (standalone `9ba5959`: `f68ff7301de03aae` / `b9d2b8cb53836bab`). Local
  evidence at `eb797c0`: suite 752/752, compiler tests 100/100, multistate
  2/2, Interop suite 25/25; CI runs are recorded in `G14_STATE.md`.
  Focused Q11 independent validation was completed at `eb797c0` (runs
  `51597901696` and `51597911609`; report
  `quality/reports/Q11_FOCUSED_VALIDATION.md` on `feat/quality-lab`
  `36bd7b5`): Q11 core/sanitizers/Studio/distribution gates and the Linux
  x86-64 LÖVE engine/L1/L2/L3/video/joystick/portable-package job passed;
  QA-020/021/033/034 corrected with executed evidence; QA-003/035/036 open.
  Q9 historical verdicts are unchanged; Q11 is focused Linux scope, not full
  acceptance and LÖVE Native stays experimental.
- After `ab7bb60`, code commits add the G14 Studio round (`8f97f0d`), the
  QA-021 E2E precondition and ledger (`b60823a`), the LOVE toolchain report
  and distribution checks (`51bf851`), and the symbols E2E / terminal-safe
  chords (`d1a13e0`); the rest is documentation. Their CI evidence is in
  `G14_STATE.md` (G14.6).

## Exact component revisions

| Component | Source branch | Exact commit | Status |
| --- | --- | --- | --- |
| TermLib / LuaMake / Studio | `integration/g10-luanc` | `eb797c0` (integrated DYNABI 6 + Interop I5 tree) + docs | **last fully green own-CI checkpoint `465793b`** (G10 51502163337, matrix 51502163309 + 51502169327, Quality lab 51502169272, luanc 51502169276); Q9 independently evaluated product `2c4f2f8` (DYNABI 4); DYNABI 6 + Interop candidate `eb797c0` Q11 focused validation passed on Linux x86-64 (runs `51597901696`/`51597911609`, report `36bd7b5`; QA-020/021/033/034 corrected in lab); integration CI at docs head `ad5f204` recorded in `G14_STATE.md`; Q9 verdicts unchanged, no full ecosystem acceptance |
| LuaNC compiler | `feat/lua-native-compiler` | `9ba5959` (G12.6, **DYNABI 6**, D-016; branch docs tip `0fec9bd`) | **fully green checkpoint (own CI)**: luanc 51501693144 + matrix 51501693145; merged as `21b013f`, integrated with Interop hooks at `eb797c0`; Q11 focused gates passed at `eb797c0` (strict/native dynamic remain RECHAZAR; `errors:46`/`gc:122` unresolved); no full acceptance. Previous integration checkpoint `978df44` (DYNABI 5, merged `4805c45`) own CI green, no independent verdict. Q9's integrated compiler was `ab920b2`/`d560842` at product `2c4f2f8`, **DYNABI 4**; independent LuaNC `b29a86f`/`8c9ed1e` was DYNABI 5 |
| Interop / LÖVE Native | `feat/luanc-interop` | `9c682b9` (I5 checkpoint; docs tip `aa0bc24`); owner CI 51515845512 green 11/11 | integrated on **DYNABI 6** into `integration/g10-luanc` by `fd437e8` (path fix `066cb34`, completion `88741fa`, `b5d763c`, `d5debb0`, `78933ed`, `eb797c0`); last independent own-scope approval `9e300d8` (Q4/Q6); Q9 at `2c4f2f8` NO VERIFICADO; integrated runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; Q11 focused validation passed on Linux x86-64 (Interop 25/25 gcc/clang, ASan/UBSan incl GC stress 50, install 8/8, audit; LÖVE L1/L2/L3/video/joystick/portable package; QA-033/034 corrected); owner CI green at `ad5f204`; LÖVE remains experimental/opt-in; Android NativeActivity AOT prototype executed in a local emulator (`docs/ANDROID_PROTOTYPE.md`); LÖVE Android/physical devices next |
| Quality Lab | `feat/quality-lab` | `36bd7b5` (Q11 report; pin/workflow `ebbf958`) | Q9 closed at `2b18ee9` and verdicts unchanged; **Q11 focused validation at `eb797c0` passed** (runs `51597901696`/`51597911609`, report `quality/reports/Q11_FOCUSED_VALIDATION.md`); QA-020/021/033/034 corrected, QA-003/035/036 open; no active Q10 campaign; focused Linux x86-64 evidence only |

Integration requirements for a compiler checkpoint and for Interop are
written in `docs/INTEGRATION_LEDGER.md` (ABI, runtime signature, CI, native
tests, sanitizer tests, LÖVE walkthrough, distribution guarantees).

Integrated compiler subtree = LuaNC `9ba5959` (merged as `21b013f`) + the
same 3 integration patches (`emit.lua` runtime search, `luanc_rt.c`
sibling-compiler lookup, `pty_apps.py` torn-path normalization) + the
guarded `LNC_INTEROP` runtime hooks and per-state AOT pools (D-017) from the
Interop migration (`eb797c0`). **DYNABI 6** (`luanc-dynamic-6`); integrated
runtime signature `e15efcb726b4e995`, header `ce4f032c1d64eb6c` (standalone
`9ba5959` runtime `f68ff7301de03aae`, header `b9d2b8cb53836bab`; modules are
never shared across trees). Q9's independently tested product was `2c4f2f8`,
whose compiler subtree was `d560842` based on `ab920b2` and **DYNABI 4**,
not `978df44`/DYNABI 5 or `eb797c0`/DYNABI 6. Independent LuaNC
`b29a86f`/`8c9ed1e` used DYNABI 5. The intermediate DYNABI 5 checkpoint
`978df44` (merged `4805c45`), the earlier DYNABI 6 product `5dfe2e7` and the
integrated interop candidate `eb797c0` remain distinct historical
checkpoints; the latter received Q11 focused validation (passed on its
executed Linux x86-64 scope; report on `feat/quality-lab` `36bd7b5`), while
Q9 remains historical at `2c4f2f8` and no full ecosystem acceptance is
declared.

## Completed work (this round)

- **QA-020**: attributed and fixed at the probe: the lab job exports
  `LUA=lua5.4` globally and the launcher's documented first line honors
  `$LUA`; the probe now tests the default with `env -u LUA` and the override
  separately. CI: four modalities 22/22, probe and override PASS.
- **QA-021**: reproduced and attributed: the lab's g11 step adds
  lua-language-server to `GITHUB_PATH` in the same step that runs the E2E, so
  it is not on PATH. Local reproduction with the server hidden has the exact
  g11 signature (only `completion dialog opened` fails). E2E now prints a
  `PRECONDITION` line and labels the check. QA-021 remains a documented
  limitation until the lab re-executes with the server exported.
- **Distribution**: `dist_native_check.sh` asserts the C runtime file set is
  unchanged across upgrade and rollback, exercises the generated launcher
  with `LUA` unset and with an explicit override; archives are reproducible
  (two consecutive builds byte-identical).
- **Studio**: build progress/cancel states (`studio/buildstate.lua`),
  diagnostics navigation (`studio/diagnostics.lua`, Shift-F9 /
  Alt-Shift-F9), global search options (`studio/search.lua`, ignore case,
  live count, limit), symbols outline driven in the E2E (Alt-O, 19 checks),
  workspace state saved every 5 s, complete key list in help and docs.
- **LÖVE Native integration**: Interop I5 migrated onto DYNABI 6 and merged
  (`fd437e8`), absolute paths fixed (`066cb34`), completed (`88741fa`) and
  hardened (`b5d763c`, `d5debb0`, `78933ed`, `eb797c0`):
  LuaMake `init --template love-native`, full `check` diagnostics and ABI
  identity, `build/run/package` orchestration, platform packages
  (Linux portable, Windows PE, macOS dylib bundle) with `love-native.json`
  hashes, incremental registry handling, Studio CREATE/configure/check/
  build/run/package palette actions, Linux/ARM64/macOS/Windows lifecycle CI
  jobs and local tests (suite 752/752, compiler 100/100, multistate 2/2,
  Interop 25/25). Experimental and opt-in; Q11 independent Linux x86-64
  validation passed (runs `51597901696`/`51597911609`); QA-033/034 corrected.
- **Corpus**: `python3-xcbgen` in the corpus image made `raylib-xmake-starter`
  equivalent (run 51473377279); union 25/30; the five remaining inspected
  statically and classified (benchbox, xmake-template: Xmake internals;
  Termina, ttp: upstream both-fail; pybind11_xmake: environment-divergent).
- **Documentation**: `G14_STATE.md`, `INTEGRATION_LEDGER.md`,
  `HANDOFF_G14.md`, updated `G13_STATE.md`, `distribution.md`,
  `love-native.md`, `studio.md`, `pending.md`, `external-projects.md`, PR #1
  body, PR #2 comments (QA-020 attribution, QA-021 attribution).

## Pending integrations

- **Remaining after Q11**: QA-003 (nondeterministic), QA-035/036 (open
  intermittent) and LuaNC official gaps `errors:46`/`gc:122`; Strict LuaNC
  AOT and Native Dynamic stay RECHAZAR; Q9 remains historical and Q11 is
  focused Linux x86-64 evidence (independent lab cannot execute macOS,
  Windows or ARM64); LÖVE Native stays experimental/opt-in; Android/LÖVE
  Android remains a separate next front.
- **Android application prototype**: the NativeActivity AOT prototype was
  built and executed in a local Android 14 x86_64 emulator
  (`docs/ANDROID_PROTOTYPE.md`, combined APK sha256 `3eedbc0d...`); NDK
  compile-only is not execution, emulator evidence is not physical-device
  coverage, and LÖVE Android plus a CI emulator job remain next steps.
- **CI at `ad5f204` (docs-only over `eb797c0`)**: G10 integration
  `51597178368` success (4/4), matrix `51597178296` push / `51597186922` PR
  success (10/10 each), luanc-interop `51597178329` push success (12/12,
  incl. Linux x86-64/ARM64, Windows, macOS, ASan+GC stress, LuaMake
  lifecycle), Quality lab workflow PR `51597186910` success (CI workflow,
  not independent acceptance); luanc PR `51597186915` **success** (all 14 executed jobs incl. macOS clang, six Lua units, native differential clang/gcc, ASan+UBSan differential, cross aarch64, Android Bionic, distribution, TermLib apps PTY; benchmarks/diagnostics skipped by design).
  The PR-interop run `51597186899` is a queued duplicate of the green push
  run.
- No merge into `main`, no release tag, no publication without explicit
  owner authorization.

## Reproduction commands

```sh
# base checks (light)
lua5.4 tests/run.lua                         # 752 passed, 0 failed
LUA=lua5.4 python3 tests/studio_e2e.py       # 19 checks, exit 0 (needs lua-language-server + clangd)
# QA-021 negative reproduction
PATH=/usr/bin:/bin LUA=/usr/bin/lua5.4 python3 tests/studio_e2e.py
# integration contracts and distribution are CI jobs
lua5.4 tools/g10_native_contract.lua         # 4 modalities + launcher probe/override
sh tools/dist_native_check.sh                # native distribution acceptance
lua5.4 tools/dist.lua package                # reproducible conventional archives
# integrated LOVE Native lifecycle (real engine; CI installs deps/patch)
bash tests/love_lifecycle.sh <love-src> <work-dir> [<prebuilt-cmake-dir>]
# portable macOS/Windows lifecycle
bash tests/love_lifecycle_auto.sh <love-src> <work-dir> <build-dir>
# corpus selective
gh workflow run corpus.yml --ref integration/g10-luanc \
  -f manifest=corpus/g10_manifest.lua -f only=raylib -f shards=1
```

## CI runs

| Check | Run | Result |
| --- | --- | --- |
| `ab7bb60` G10 integration / matrix / Quality lab / luanc | 51478937079 / 51478937037, 51478943539 / 51478943446 / 51478943475 | all success (incl. macOS) |
| `51bf851` G10 integration (distribution checks) / Quality lab | 51488217245 / 51488224054 | success / success |
| `465793b` G10 integration / matrix / Quality lab / luanc | 51502163337 / 51502163309, 51502169327 / 51502169272 / 51502169276 | **all success** (fully green checkpoint) |
| `9ba5959` compiler checkpoint (DYNABI 6) | luanc 51501693144, matrix 51501693145 | **all success**; merged as `21b013f` |
| Q9 independent at product `2c4f2f8` / `ab920b2` (DYNABI 4) | g11 51442144114; deep 51447124846; buildbench 51448539744 | independent verdicts in `../TermLib-quality/quality/ACCEPTANCE.md`; not Q9 at `978df44` |
| Interop I5 owner CI at `9c682b9` (DYNABI 4, not independently verified) | luanc-interop 51511073378 | **success**, 11/11 jobs per `compiler/interop/HANDOFF.md` / campaign request; campaign trigger 2 exists, still needs DYNABI 6 rebase and independent validation |
| `5dfe2e7` DYNABI 6 integrated expectation | G10 integration 51510395940: contract 22/22 ×4, probe + override PASS, distribution ok; matrix 51510400289 + 51510395853 success; Quality lab 51510400321 success (CI workflow, not independent acceptance); luanc 51510400279 every job success except `macOS (clang)` cancelled by the runner (re-run requested) |
| `d1a13e0` G10 integration / matrix / Quality lab / luanc | 51489335920 / 51489342078, 51489335919 / 51489342081 / 51489342074 | **all success** (fully green checkpoint) |
| `51bf851` G10 integration / matrix / Quality lab | 51488217245 / 51488217236, 51488224124 / 51488224054 | success (its `luanc` 51488224034 cancelled by the next push) |
| Corpus selective raylib | 51473377279 (at `397bd48`) | success, equivalent-build |
| `ad5f204` (docs over `eb797c0`) G10 integration / matrix / Quality lab | 51597178368 / 51597178296, 51597186922 / 51597186910 | success / success (two events) / success (CI workflow signal, not independent acceptance) |
| `ad5f204` luanc-interop push | 51597178329 | **success 12/12** (incl. macOS, Windows, Linux ARM64, LÖVE Native jobs, ASan+UBSan+GC stress, LuaMake lifecycle) |
| `ad5f204` luanc PR | 51597186915 | **success** (all 14 executed jobs incl. macOS clang, six Lua units, native differential clang/gcc, ASan+UBSan differential, cross aarch64, Android Bionic, distribution, TermLib apps PTY; benchmarks/diagnostics skipped by design) |
| Q11 independent at `eb797c0` | Q11 51597901696, LÖVE 51597911609 | **success** all four Q11 gates and the independent LÖVE Linux x86-64 job; report on `feat/quality-lab` `36bd7b5` |

## Known failures / limitations

- QA-021 (environment-conditioned lab assertion at Q9 product `2c4f2f8`,
  documented in the alpha claim, regression test kept; attributed to luals
  missing from PATH in the lab's g11 step). **Q11 at `eb797c0` re-executed
  QA-021 as PASS 3/3, 19 checks each, with lua-language-server 3.19.4 and
  clangd verified on PATH**; corrected in the lab. Q9's historical verdict
  at `2c4f2f8` is unchanged; no active Q10 campaign.
- QA-020: RECHAZAR at Q9 product `2c4f2f8`; **Q11 at `eb797c0` re-executed
  the fixed independent probe as PASS** (default with `env -u LUA` and
  masked interpreters; explicit `LUA=lua5.4` override checked separately,
  exit 99); corrected in the lab. Q9 historical verdict remains; nothing
  merges to `main`.
- Experimental components not approved: LuaNC (Q9 at product `2c4f2f8` /
  integrated LuaNC `ab920b2`, subtree `d560842`, **DYNABI 4**: AOT strict
  9/32, Native Dynamic 15/32, both RECHAZAR; QA-003/023/025/026/031/032/033/
  035/036), LÖVE Native (Q9 RECHAZAR como experimental), Interop SDK (Q9 NO
  VERIFICADO; approved only in its own scope at `9e300d8` in Q4/Q6). The
  I5 `9c682b9` tree was migrated onto DYNABI 6 and integrated at `eb797c0`
  (runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`); Q11 focused
  validation at `eb797c0` passed (Interop gcc/clang 25/25, ASan/UBSan 25/25
  with and without GC stress 50, install 8/8, audit, QA-033/034 corrected;
  independent LÖVE Linux x86-64 L1/L2/L3/video/joystick/package passed).
  Q9 historical verdicts remain unchanged; Q11 is focused Linux evidence,
  LÖVE Native stays experimental/opt-in and no full ecosystem acceptance is
  declared. Independent LuaNC `b29a86f`/`8c9ed1e` used DYNABI 5; the
  intermediate `978df44` (DYNABI 5) and DYNABI 6 product `5dfe2e7` remain
  without a full independent verdict; `eb797c0` has Q11 focused validation
  only.
- **LuaNC documented limitations** (`compiler/docs/limitations.md`):
  L-026 (strict AOT has no bytecode loader for `load(string.dump(f))`),
  L-038 (high-volume `constructs` exceeds the 900 s official timeout because
  each distinct `load()` chunk needs external native C compilation; no
  interpreter or bytecode VM is introduced to evade this), L-011 (debug
  locals/C-stack temporary differences) and L-023 (GC semantic differences).
  QA-003, QA-023, QA-026, QA-035 and QA-036 are **not independently closed**.
- LOCAL heavy builds are not allowed: the native contract/distribution
  builds run in GitHub Actions (the local memory guard kills them).
- The queue on GitHub Actions was slow in this round; a queued run is not a
  result until it completes.

## Recommended next actions

1. Final CI at the docs head `ad5f204` (docs-only over `eb797c0`) is recorded
   above; the PR-interop duplicate `51597186899` may remain queued/cancelled
   because the push run `51597178329` already completed green.
2. Q11 focused validation is complete at `eb797c0`; Q9 is closed and Q11
   does not rewrite Q9 verdicts. No active Q10 campaign: request a new
   focused round only on a new concrete trigger (a new consolidated compiler
   checkpoint, a new integrated candidate fixing a named blocker, or a new
   Interop checkpoint).
3. Remaining open work: QA-003 (nondeterministic), QA-035/036 (intermittent
   crashes), LuaNC official gaps `errors:46`/`gc:122`; Strict LuaNC AOT and
   Native Dynamic remain RECHAZAR; LÖVE Native stays experimental/opt-in;
   Android physical/LÖVE Android remains a separate front.
4. Release work still requires explicit owner authorization: do not merge to
   `main`, tag or publish without it; regenerate distribution hashes at the
   release tag and record the final CI/evidence for that exact commit.
