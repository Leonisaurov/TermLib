# Q11 focused validation report

Date: 2026-12-24. This is a focused, revision-specific round requested by
`docs/Q11_INTEROP_REQUEST.md` for the integrated DYNABI 6 + Interop product.
It is **not** a replacement for Q9 and it does not rewrite any Q9 row,
verdict, pin or piece of evidence. Q9 remains historical at product
`2c4f2f8` (integrated compiler subtree `d560842` based on `ab920b2`,
**DYNABI 4**). Q11 evaluates a different, later commit: product
`eb797c0`, **DYNABI 6**.

## Pins

| Component | Commit | Notes |
| --- | --- | --- |
| Quality Lab | `ebbf958a5d0e6c82083128e3fc2eb7718b0a4313` (branch `feat/quality-lab`) | lab workflow + pin used by both Q11 runs |
| Integrated product | `eb797c0c8deac30ce35fac7b66d9c657bb580670` | final code commit on `integration/g10-luanc`; docs head `ad5f204` (`a55476f` macOS sdl2-compat/libSDL3 package fix, `eb797c0` CI `-O0` build; later commits are docs/tests diagnostics) |
| Integrated compiler | same `eb797c0` tree (own `compiler/` subtree) | LuaNC `9ba5959` merged as `21b013f`, plus the three integration patches and the Interop/D-017 hooks |
| Interop tree | same `eb797c0` tree | I5 source checkpoint `9c682b9`/docs `aa0bc24` integrated and migrated onto DYNABI 6 |
| Pin file | `quality/pins/q11.pin` | `PRODUCT_REF=LUANC_REF=INTEROP_REF=eb797c0...`, expected signatures below |

Runtime identity checked at the pin:

- DYNABI: **`luanc-dynamic-6`** (`emit.lua:12` and `luanc_rt.c:2940` agree).
- Integrated runtime signature: **`e15efcb726b4e995`**; header
  **`ce4f032c1d64eb6c`**.
- Standalone LuaNC `9ba5959` signatures remain distinct
  (`f68ff7301de03aae` / `b9d2b8cb53836bab`); modules are never shared across
  trees.
- Interop SDK ABI version: `LNC_ABI_VERSION=1`; the AOT registry and CLI
  version path consume `emit.DYNABI`.

## Runs and artifacts

| Run | Lab head | Result | Artifacts |
| --- | --- | --- | --- |
| Q11 focused run `51597901696` | `ebbf958` | **success**: all four Q11 jobs success | `q11-core`, `q11-sanitizers`, `q11-studio`, `q11-distribution` |
| LÖVE Native focused run `51597911609` (`profile=love`, `interop_ref=eb797c0`) | `ebbf958` | **success**; job `LOVE Native ...` `159479153488` success | `love-native-51597911609` |

Exact job IDs, timestamps, artifact IDs and URLs are in
`quality/reports/q11-evidence/checkpoints-q11.txt`. Raw logs, JSON/MD
reports, statuses, provenance and LÖVE logs are in
`quality/reports/q11-evidence/`.

An earlier dispatch on lab `256ff6e` (pin `fcd15c3`, same product code as
`eb797c0` except the macOS package script and CI workflow) passed core,
Studio and distribution, and exposed two lab-harness problems:

1. the sanitizer job compiled `coroutine` with `-O1` under ASan/UBSan and
   exceeded the lab's 120 s per-file compile limit; the integration front
   independently adopted `-O0` (`eb797c0`);
2. the lab's portable-package step picked the `love` executable after
   `ci_love_native.sh`'s final joystick fixture had rebuilt it with the
   joystick AOT registry.

Both were harness bugs, fixed in `ebbf958` (`-O0` sanitizer flags, L1 AOT
rebuild before packaging, exact executable path, verified focus), then the
pin was advanced to `eb797c0` and both runs were repeated. The superseded
run is recorded in `checkpoints-q11.txt`; it is not the final evidence.

## Core gate (job `159479119002`, success)

| Check | Executed result |
| --- | --- |
| Q11 ABI contract (`q11_abi.lua`) | **9/9 PASS** — `luanc-dynamic-6`, integrated runtime/header signatures, distinct standalone signatures, AOT registry and CLI use `emit.DYNABI`, SDK ABI version 1 |
| TermLib suite on product tree | **752 passed, 0 failed, 0 skipped** |
| Compiler tests | **100 passed, 0 failed** |
| Compiler differential, gcc / clang (`-O1`) | **40 passed, 0 failed** / **40 passed, 0 failed** |
| Dynamic tests / dynamic cache and ABI | **5 passed, 0 failed** / **17 passed, 0 failed** (cache identity, corruption rebuild, ABI and runtime mismatch rejection) |
| LuaMake contract tests | **14 passed, 0 failed** |
| Interop suite gcc / clang | **25 passed, 0 failed** / **25 passed, 0 failed** |
| Interop install/relocate | **8 passed, 0 failed** |
| Interop artifact audit | **passed** (no Lua library linked, no undefined/PUC symbols, machine code, empty environment) |
| Four native contract modalities | **22/22 each**: conventional, native, native with LuaNC backend, native with interpreters masked |
| QA-020 launcher, product contract | no-interpreter probe PASS; `$LUA` override PASS |
| QA-020 independent lab probe | **PASS** — default with `env -u LUA` and interpreter shims masked prints `launcher-ok`; explicit `LUA=lua5.4` override invokes the shim (exit 99) |
| Official focused PUC differential, strict | 5 files: **3 pass** (incl. `coroutine` XPASS), **2 known** (`errors` at `errors.lua:46`, `gc` at `gc.lua:122`), **0 NEW** |
| Official focused PUC differential, dynamic | 5 files: **3 pass** (incl. `coroutine` XPASS), **2 known** (same `errors:46`, `gc:122`), **0 NEW** |
| Differential corpus, strict (`-O0/-O1/-O2`, GC stress 50) | **100 checks: 92 ok, 0 new, 8 known, 4 fixed** (`12_env_load` and `23_stdlib_inventory` known at every level/GC stress; `06_coroutines` fixed at every level/GC stress) |
| Differential corpus, Native Dynamic | **8 checks: 7 ok, 0 new, 1 known** (`dyn_02_load_error` chunk-name path wording) |
| Inherited findings (`quality/repro`) | **60 checks: 57 pass, 3 XPASS, 0 known failures, 0 new**; the 3 XPASS are QA-003 at `-O0/-O1/-O2` (nondeterministic finding stays open) |

The Q11 official baseline is a new, explicitly documented file
(`quality/oracle/baseline-q11-{strict,dynamic}.txt`); the historical Q9
baseline files are untouched. Classifying `errors:46` and `gc:122` as known
does not accept LuaNC: they are unresolved conformance gaps, and Strict
LuaNC AOT / Native Dynamic remain **RECHAZAR**.

## QA-020 and QA-021 re-execution

- **QA-020 — re-executed PASS at `eb797c0`.** The product's four contract
  modalities are 22/22, the product contract launcher probe passes with
  `LUA` unset and separately honors an explicit override, and the lab's
  independent probe (artifacts under `quality/.work/product/build/native/`)
  passes both cases with interpreter shims first on `PATH`. Q9's failure is
  attributed to the lab job exporting `LUA=lua5.4` while the launcher
  documents `$LUA` precedence; the old probe tested the override instead of
  the default. The Q9 verdict on `2c4f2f8` is preserved historically.
- **QA-021 — re-executed PASS at `eb797c0`.** `lua-language-server 3.19.4`
  is installed and verified on `PATH` before the E2E (and `clangd` is
  present), then the Studio E2E passes **3/3 attempts, 19/19 checks each**,
  including completion dialog and inserted text, diagnostics, symbols, run,
  cancel and clean exit. Q9's failure is attributed to appending to
  `GITHUB_PATH` in the same g11 step that ran the E2E; `GITHUB_PATH` only
  affects later steps. The Q9 verdict on `2c4f2f8` is preserved historically.

## Sanitizers and memory management (job `159479119080`, success)

- ASan+UBSan Interop suite (clang, leak detection on): **25/25 passed**
  (SDK, lfs, lpeg, luasocket, serpent, lume, host embedding, bindings,
  GC-stress and native package checks).
- Same suite with `LUANC_GCSTRESS=50`: **25/25 passed**.
- Multistate AOT shared-registry test (ASan/UBSan + GC stress, 10 cycles):
  **2/2 passed**.
- Sanitizers-effective check: PASS (UBSan catches signed overflow; ASan
  catches heap overflow).
- Focused official files under ASan/UBSan (strict): **3 files, 2 pass
  (`coroutine` XPASS, `closure`), 1 known (`errors:46`), 0 NEW**, no
  sanitizer diagnostic. `-O0` is used so the 2.3 MB LPeg/sanitized compile
  fits the 120 s per-file limit.

QA-033's lume use-after-free is therefore **re-executed cleanly** in this
integrated tree; QA-035 (`coroutine` intermittent crash) still passes this
run but is **not closed**.

## Studio gate (job `159479119131`, success)

Environment on `PATH`: `/home/runner/.local/luals/bin/lua-language-server`
(version `3.19.4`) and `/usr/bin/clangd`. Three independent E2E runs:
`q11-studio-e2e-1..3` each status 0 with 19/19 PASS. This is the
re-execution of QA-021 described above.

## Distribution gate (job `159479119182`, success)

- Reproducible conventional archives, two consecutive builds byte-identical:

  | Archive | Files | SHA-256 |
  | --- | ---: | --- |
  | `termlib-0.5.0-dev.tar.gz` | 395 | `41fa311874de7aa11d9741b58bcab936caa74c1aa07396f6cde0701d6645f5eb` |
  | `luamake-0.5.0-dev.tar.gz` | 76 | `9c573300ec3bbed826b69cda0be0a76efda3f93101cb078606ba8de49cff811b` |

  These match the hashes documented for the clean `eb797c0` archive in
  `integration/g10-luanc` `docs/distribution.md`.
- `tools/dist_native_check.sh`: restore, install, upgrade, rollback,
  relocate, masked use, explicit AOT compilation and uninstall (removed 52
  files) pass; all six applications (notes, dbexplorer, logviewer, files,
  monitor, studio) start, interact and exit with termios restored; final
  line `native distribution: ok`.

## LÖVE Native focused run (job `159479153488`, success)

The LÖVE job is `continue-on-error` in the workflow, so it is the **job**
conclusion that matters: `LOVE Native (authentic engine, L1 + L2 + package)`
completed **success** (run `51597911609`). With all patches from the pinned
tree and the pinned LÖVE source `6eb8d546...`:

- **L1**: authentic engine built; window, rendering, input, update and clean
  exit verified; native audit passed (no game source, own engine linked, no
  PUC/LuaJIT symbols). Game log: `reason=escape frames=5214 ...`.
- **L2**: images, quads, fonts, canvas, shader, camera, audio, physics,
  mouse, resize, persistence verified; reference comparison and audit
  passed.
- **L3**: threads, channels, thread errors and restart verified; reference
  comparison and audit passed. This is a **single** L3 run: the lab profile
  leaves `LOVE_NATIVE_STRESS=0` (the 100-run GC-stress L3 loop is an owner
  CI job, not re-executed by this lab profile).
- **Video**: Ogg/Theora stream decoded, drawn and advancing, with reference
  comparison.
- **Joystick**: SDL virtual device events reach the game in the hook build;
  conventional LÖVE sees no device.
- **Portable package**: repackaged the L1 executable (the lab rebuilds the
  L1 AOT after the joystick fixture), removed the build-tree RUNPATH,
  executed `./run.sh` from its own directory with a fresh HOME; packaged
  game exited 0 after Escape (`reason=escape frames=1713`), package output
  and Xvfb logs captured in `q11-evidence/love/`.

Scope limit: this is independent Linux x86-64 evidence. Windows, macOS and
Linux ARM64 LÖVE jobs run on the integration front's CI; they are not
independently executed by this Linux lab.

## Findings revalidated in Q11

| Finding | Q11 state at `eb797c0` |
| --- | --- |
| QA-020 native launcher | **CORRECTED in the lab** — independent probe passes with `LUA` unset/masked interpreters and checks the override separately |
| QA-021 Studio completion PATH | **CORRECTED in the lab** — server verified on PATH; E2E 3/3, 19 checks each |
| QA-033 lume ASan use-after-free | **CORRECTED with executed evidence** — ASan/UBSan 25/25 and GC-stress 25/25 both pass the lume suite |
| QA-034 LÖVE build script permission | **CORRECTED with executed evidence** — mode `100755`, invoked through `bash`, independent LÖVE run passes |
| QA-035 `coroutine` intermittent segfault | **NOT CLOSED** — passes strict/dynamic and focused ASan, but intermittent; one clean campaign is not proof |
| QA-036 `calls` intermittent segfault | **NOT CLOSED** — not re-executed by the focused Q11 official set |
| QA-003 `coroutine.wrap` error object | **STILL OPEN/NONDETERMINISTIC** — 3 XPASS at `-O0/-O1/-O2`, not treated as a fix |

## Per-front Q11 result (focused scope)

| Requested front | Q11 independent result |
| --- | --- |
| 1. GC concurrency fixes and rooting correctness | **PASS on Linux x86-64**: ASan+UBSan Interop 25/25 with and without GC stress 50; multistate 2/2 |
| 2. L3 stress | **Single L3 PASS**; repeated 100-run GC-stress loop not run by this lab profile |
| 3. Native module compatibility | **PASS**: gcc/clang Interop 25/25, ASan/UBSan/GC stress 25/25, install/relocate 8/8, audit pass, SDK ABI 1 |
| 4. LÖVE lifecycle | **Independent engine/L1/L2/L3/video/joystick/portable-package PASS on Linux x86-64**; LuaMake lifecycle and other platforms are owner/integration CI results, not this lab profile's evidence |
| 5. Windows and macOS distribution | **Not executed by this Linux lab**; integration CI owns those jobs |
| 6. Linux ARM64 | **Not executed by this Linux lab**; integration CI owns the ARM64 jobs |
| 7. Runtime and ABI compatibility | **PASS**: DYNABI 6 in emit/runtime, integrated signatures match pin and differ from standalone `9ba5959`, cache/ABI rejection tests 17/17, conventional alpha unaffected |

## Q9 preservation and status

Q9's official verdicts at product `2c4f2f8` / compiler subtree `d560842`
(**DYNABI 4**) are **not changed**:

- conventional G14 product **ACCEPT** (TermLib APROBAR, LuaMake APROBAR,
  Studio APROBAR CON CONDICIONES — QA-021, TermLib Native APROBAR);
  conventional alpha APROBAR CON CONDICIONES; integrated ecosystem RECHAZAR;
- native launcher **RECHAZAR** (QA-020);
- Strict LuaNC AOT **RECHAZAR**; Native Dynamic **RECHAZAR**;
- Interop SDK **NO VERIFICADO**;
- LÖVE Native **RECHAZAR como experimental**;
- Q9 critical reviewer, mode B, round 4: **APPROVE**.

Q11's focused conclusion for `eb797c0` is limited to what was executed:
**all Q11 gates and the independent LÖVE job passed**, QA-020/021/033/034
are revalidated/corrected with executed evidence, and Interop/LÖVE fronts
are independently exercised on Linux x86-64 under the stated scope. It does
**not** declare the ecosystem accepted, does not close QA-003/035/036, does
not change LuaNC's rejected verdicts (`errors:46` and `gc:122` remain known
unresolved failures), and does not make LÖVE Native a supported/stable
component (it remains experimental and opt-in; cross-platform evidence
belongs to CI). A release still requires owner authorization and a fresh
tagged build; nothing was merged to `main` or published.

## Reproduce

```sh
# pin and workflow are on feat/quality-lab at ebbf958 (run dispatch):
gh workflow run quality.yml --ref feat/quality-lab -f profile=q11
gh workflow run quality.yml --ref feat/quality-lab -f profile=love \
  -f interop_ref=eb797c0c8deac30ce35fac7b66d9c657bb580670
```

Raw evidence lives in `quality/reports/q11-evidence/` and is derived from
the artifacts listed in `checkpoints-q11.txt`.
