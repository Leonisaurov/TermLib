# G14 state

Work branch `integration/g10-luanc`, pull request #1. Nothing is merged into
`main` and no release is published without the owner's authorization.

## G14.0 - Reconciliation of the four fronts

Observed at the start of the round (`git fetch origin`, `gh run list`). The
newest consolidated checkpoint is used, never an agent's moving tip.

| Front | Branch | Head observed | Consolidated revision | Own CI at observation | Category |
| --- | --- | --- | --- | --- | --- |
| LuaNC | `feat/lua-native-compiler` | `270a4c0` (G12) | **`978df44`** - last fully green | `978df44`: luanc 51424255080 + matrix 51424255103 green; tip `270a4c0`: luanc 51445695528 red, matrix green | consolidated, merged (`4805c45`); the tip is not chased |
| Interop | `feat/luanc-interop` | `e2a904b` | none green at observation | tip runs queued/in progress; earlier tips red | experimental candidate, not incorporated |
| Quality Lab | `feat/quality-lab` | `2b18ee9` (Q9) | **Q9** consolidated | independent gate; Q9 closed; Q9 tested product `2c4f2f8` and integrated LuaNC `ab920b2`/subtree `d560842` (**DYNABI 4**) | no active Q10 campaign |
| TermLib | `integration/g10-luanc` | this branch | G13 as the integration base | CI per head | integration base |

Validated checkpoints and candidates are different things: `978df44` has
green own CI and is merged (`4805c45`), but it was **not** independently
evaluated. Q9 evaluated product `2c4f2f8` (compiler subtree `d560842` based
on `ab920b2`, DYNABI 4); independent LuaNC `b29a86f`/`8c9ed1e` is DYNABI 5.
The DYNABI 6 integration at product `5dfe2e7` (compiler checkpoint `9ba5959`
merged as `21b013f`) is a later distinct checkpoint whose independent Quality
Lab verdict is pending/unavailable. The Interop tip and post-`978df44` LuaNC
work are experimental candidates, and a tip whose own CI is red is not a
checkpoint.

## Quality Lab status (Q9 authoritative)

Q9 (`feat/quality-lab` `2b18ee9`) is closed; there is no active Q10
campaign. Its official verdicts at product `2c4f2f8` are unchanged:
conventional G14 product accepted (TermLib APROBAR, LuaMake APROBAR, Studio
APROBAR CON CONDICIONES with QA-021, TermLib Native APROBAR); native launcher
RECHAZAR (QA-020); Strict LuaNC AOT RECHAZAR; Native Dynamic RECHAZAR;
Interop SDK NO VERIFICADO; LÖVE Native RECHAZAR como experimental;
conventional alpha APROBAR CON CONDICIONES; integrated ecosystem RECHAZAR.
Critical reviewer, mode B, round 4: APPROVE. Passing CI, including the
integration CI's `Quality lab` workflow run, is not independent acceptance.
A new Quality Lab round requires a concrete trigger (see
`docs/INTEGRATION_LEDGER.md`); `5dfe2e7` incorporates the validated compiler
checkpoint `9ba5959` (trigger 4), and Interop's I5 checkpoint `9c682b9`
(owner CI run 51511073378 green, not independently verified) meets trigger 2.
These justify focused validation requests at those exact commits, without
launching a broad or repetitive campaign or treating CI as acceptance.

**Q11 focused validation was executed** at product `eb797c0`
(`feat/quality-lab` pin/workflow `ebbf958`, report `36bd7b5`): runs
`51597901696` (Q11 core, sanitizers, Studio QA-021 and distribution all
success) and `51597911609` (independent LÖVE Linux x86-64 job success).
Report: `../TermLib-quality/quality/reports/Q11_FOCUSED_VALIDATION.md`.
QA-020, QA-021, QA-033 and QA-034 were corrected in the lab with executed
evidence; QA-003, QA-035 and QA-036 remain open; Strict LuaNC AOT and Native
Dynamic remain RECHAZAR (`errors:46`, `gc:122` unresolved). Q11 is focused
Linux x86-64 validation, not a full ecosystem acceptance; all Q9 verdicts
and pins remain unchanged.

## G14.1 - Convergence with LuaNC G12

- Merged first the G11 checkpoint `ab920b2` (as `d560842`; one conflict in
  `luanc_rt.c`: the owner's `--load-chunk` wrapping wins, the local
  sibling-compiler discovery `lnc_compiler_path` is kept), then the G12
  checkpoint `978df44` (as `4805c45`, clean).
- `978df44` is the last fully green checkpoint (`luanc` 51424255080, matrix
  51424255103). It carries the **DYNABI 5** contract: `luanc-dynamic-5` in both
  `emit.lua` and `luanc_rt.c`, the runtime signature and the compiler content
  in the dynamic cache key, the process-wide statics moved into the state or
  made thread-local, the G10 debug hooks, the object cache and the compile-time
  `bench_compile.py`. The cache/ABI proof (`run_dynamic_cache_tests.lua`)
  rejects a module whose ABI string differs.
- Q9 (Quality Lab `2b18ee9`) measured the G14 candidate at `2c4f2f8` with
  DYNABI 4 and the cache benefit (15.6x `hello`, 13.7x `studio` warm);
  `4805c45` moved the integrated compiler to DYNABI 5. Q9 did **not**
  evaluate `978df44`/`4805c45`/DYNABI 5; its verdict identifies product
  `2c4f2f8` (compiler subtree `d560842` based on `ab920b2`) only.
- **DYNABI 6 merge (G14 final gate)**: `9ba5959` (G12.6, D-016) completed its
  own `luanc` 51501693144 and `matrix` 51501693145 green and was merged as
  `21b013f`, conflict-free, keeping the 3 integration patches. Integrated
  runtime signature `b6fdf0f1a7763e4b`, header `b9d2b8cb53836bab`
  (standalone `9ba5959` runtime `f68ff7301de03aae`); every DYNABI 5 cache and
  module is invalidated by identity. Product `5dfe2e7` is the distinct
  DYNABI 6 integration checkpoint, not Q9-tested; its independent Quality
  Lab verdict is pending/unavailable. After the Interop I5 migration the
  integrated candidate `eb797c0` has runtime signature
  `e15efcb726b4e995` and header `ce4f032c1d64eb6c` (same DYNABI 6); the
  focused Q11 validation at `eb797c0` passed its scripted gates and LÖVE
  Linux x86-64 job (runs `51597901696`/`51597911609`), without changing Q9
  or declaring full ecosystem acceptance. Local evidence: suite 752/752, Studio
  E2E 19/19, `luanc_rt.c`/`luanc_lib.c`/`luanc_co.c` compile with
  `cc -fsyntax-only`. Integration CI at the merged head `5dfe2e7`:
  G10 integration 51510395940 **success** (four modalities 22/22, launcher
  probe `LUA` unset + override PASS, native distribution ok), matrix
  51510400289 + 51510395853 **success**, Quality lab 51510400321 **success**
  (CI workflow, not independent acceptance), luanc 51510400279 every job
  success (including `TermLib applications (PTY, native vs reference)` and
  `distribution (clean prefix)`) except `macOS (clang)` cancelled by the
  runner; the failed job was re-run.
- The runtime and every module are rebuilt from the merged sources by the
  native contract job (the ABI is compiled in, never mixed with an old
  module).
- Local evidence after the merge: TermLib suite 733/733; `luanc_rt.c`,
  `luanc_lib.c` and `luanc_co.c` compile with `cc -fsyntax-only`; the full
  native contract build is a CI job (the local memory guard stops it at 2G).

## G14.2 - Real LOVE Native integration (integrated on DYNABI 6)

- The Interop front (`feat/luanc-interop`) reached the I5 checkpoint
  `9c682b9` (branch docs tip `aa0bc24`): owner CI runs `51515845512`
  (`aa0bc24`, 11/11 jobs green, including Linux x86-64 Windows x86-64
  Linux ARM64 and macOS arm64 LÖVE Native, gcc/clang interop, ASan+UBSan+GC
  stress, QEMU aarch64, Android/Windows compile jobs) and `51511073378`
  (`9c682b9`).  The I5 work includes the SDK registry synchronization and
  the three missing GC roots, 100 L3 stress runs under GC stress, L2/L3
  graphics/audio/physics/threads/video/joystick/corpus evidence and native
  packaging audits.
- The interop tree was migrated in one step onto the accepted **DYNABI 6**
  runtime (`9ba5959` merged as `21b013f`; no intermediate DYNABI 4 -> 5
  migration) and merged as `fd437e8`, followed by the absolute-path fix
  `066cb34`, the completion commit `88741fa`, the io.popen fallback
  `b5d763c`, the Windows host-probe + Android prototype commit `d5debb0`,
  require-alias/platform fixes + Studio LOVE E2E `78933ed`, the merged
  concurrent CI fixes `82ce115`, the stable window/macOS dylib/toolchain
  fixes + G14 docs `6aac559` and the Termux stub executable fixes `8cf8ae4`, `3a282ac`, `ba21510`, reproducible tar modes/cache exclusion `db1cecd`, macOS ad-hoc codesign + `.luamake` asset exclusion `fcd15c3`, macOS package diagnostics `4e1d129` / `804efa6`, sdl2-compat libSDL3 bundling `a55476f`, -O0 sanitizer CI build `eb797c0`:
  - compiler runtime/SDK: `LNC_INTEROP` userdata/finalizer hooks, per-state
    AOT constant pools (D-017), multi-state `lnc_aot_pool`/`lnc_aot_run`,
    `fr->cl` roots (current and suspended frames), gcstop restoration across
    errors/pcall/xpcall/callmain, userdata `__name`/`__eq` 5.4 closure, SDK
    thread/root teardown, Windows fiber close fix, Darwin module link flags,
    prefix-layout interop discovery, ABI in the AOT registry identity;
  - `compiler/interop`: complete Native SDK, authentic LÖVE patch set, AOT
    registry generator, LÖVE Native examples and packaging scripts, plus the
    macOS dylib package script and cross-platform engine build script;
  - LuaMake: `init --template love-native`, full `love check` diagnostics
    (manifest fields/modules/assets, patched engine, SDK tools/layout, host
    toolchain/target, compiler `DYNABI` == runtime `LNC_DYNABI` == accepted
    `luanc-dynamic-6`), `build`/`run`/`package` orchestration through the
    SDK tools, platform library environment, package `love-native.json`
    dependency manifest with SHA-256 hashes, incremental registry handling;
  - Studio: LOVE Native create/configure/check/build/run/package palette
    commands, framework-aware build/run tasks and diagnostics paths;
  - CI/tests: `love-native-luamake` (fresh-engine L2 lifecycle), the full
    `tests/love_lifecycle.sh` walkthrough on Linux x86-64 and ARM64, the
    portable `tests/love_lifecycle_auto.sh` on macOS/Windows, and unit tests
    (`tests/test_love.lua` and Studio helpers).
- Integrated identity after the merge: **DYNABI 6**
  (`luanc-dynamic-6`), runtime signature `e15efcb726b4e995`, header
  `ce4f032c1d64eb6c` (standalone LuaNC `9ba5959`: `f68ff7301de03aae` /
  `b9d2b8cb53836bab`; modules are never shared across trees).  LÖVE Native
  stays explicit, experimental and opt-in; it does not affect the
  conventional alpha. Independent Quality Lab focused validation Q11 was
  completed at `eb797c0` (runs `51597901696` and `51597911609`): the Linux
  x86-64 engine/L1/L2/L3/video/joystick/portable-package job passed, and QA-034
  was corrected with executed evidence. Q9 pins and verdicts remain
  unchanged; Q11 is focused scoped evidence, not full acceptance, and would
  not make LÖVE Native stable.

## G14.3 - Studio and the development experience

Done: persistent conventional/LuaNC backend choice (`18b2ce5`), compiler
diagnostics with `file:line` (existing), build/run/cancel (existing), symbols
outline of the current file (`4f1caf6`, palette `symbols`, 4 unit tests),
LOVE Native project discovery (`d15b7ab`: `love.project.lua` or
`set_framework("love")` announced at startup, palette `love-check`; 3 tests),
then the G14 Studio round (`8f97f0d`):

- `studio/buildstate.lua`: running title with elapsed seconds and line
  count, a cancelling title, and a finished footer that distinguishes
  `exit code` from `cancelled` (a cancelled job is never reported as a
  finished build with code 0); the status bar shows the running task; the
  output panel is rewritten only when its text changed (a chatty build stays
  responsive).
- `studio/diagnostics.lua`: one sorted list from build output and LSP;
  the diagnostics dialog uses it (`Diagnostics (N)`), and Shift-F9 /
  Alt-Shift-F9 (palette `diagnostic-next` / `diagnostic-prev`) walk the list
  without opening it.
- `studio/search.lua`: the global search dialog shows a live match count
  in its title, offers an `Ignore case` checkbox (after the result list so
  Tab still goes query -> results) and keeps the 300-match limit with an
  explicit "(limit reached)" summary.
- `Ctrl-Shift-O` was not usable (terminals cannot tell ctrl+shift+letter
  from ctrl+letter), so the symbol outline is Alt-O; the E2E now drives it
  (19 checks, exit 0) and showed that a lone ESC resolves after the terminal
  read timeout (documented in `pending.md`).
- Workspace state is persisted every 5 s with the drafts, not only on a
  clean exit.
- Help (F1) and `docs/studio.md` list every default chord.

QA-020 attribution (Q9): the lab job exports `LUA=lua5.4` globally, and the
launcher's documented first line honors `$LUA`. The contract probe inherited
it and exercised the override instead of the artifact's default; it now runs
the no-interpreter case with `env -u LUA` and checks the override separately.

QA-021 investigation (reproduced): the lab's g11 job downloads
`lua-language-server` and appends its directory to `GITHUB_PATH` **inside the
same step** that runs `tests/studio_e2e.py`; `GITHUB_PATH` only affects later
steps, so the server is not on PATH in that run (the minimal job exports it in
an earlier step and passes). With the server missing, `open_completion` finds
no client and never opens the dialog, which matches the recorded g11
signature exactly. Reproduced locally with the server hidden from PATH:

```
PATH=/usr/bin:/bin LUA=/usr/bin/lua5.4 python3 tests/studio_e2e.py
# FAIL completion dialog opened
# PASS completion inserted text into the buffer   (Enter is a newline)
# PASS diagnostics dialog opened                  (clangd IS on PATH)
```

With the server on PATH all 18 checks pass. The E2E now prints a
`PRECONDITION: lua-language-server is not on PATH` line and labels the check
`[lua-language-server not on PATH]`, so the next lab run names the condition
instead of leaving it as a Studio defect. QA-021 stays a documented limitation
until the lab re-executes it with the server actually exported; the product
assertion is unchanged.

Studio LOVE Native lifecycle (`88741fa`/`d5debb0`/`eb797c0`): the palette adds `love-new`
(create a template project with the framework and SDK configured),
`love-configure` (engine source, SDK directory and build directory in
`xmake.lua`), `love-check`, `love-build`, `love-run`, `love-package` and
`love-stop`; generic build/run (`F3`/`F4`) select the explicit `love
build`/`love run` tasks for LOVE projects and never pass conventional
backend flags to them.  Build progress, cancellation, diagnostics
navigation (LOVE check diagnostics carry absolute `file:line`) and the
existing PTY E2E behaviour are preserved; `studio/love.lua` unit tests cover
create/configure/task selection.

`tests/studio_love_e2e.py` drives the LOVE palette workflow in a PTY against
a stub SDK (startup detection, `love-check`, `love-build`, `love-package`
exit 0, `love-native.json` and AOT registry artifacts) and is wired into the
matrix `studio-e2e` job; local run: all 7 checks pass, clean Ctrl-Q exit.

Pending: a build progress indicator beyond the output panel title and the
advanced search roadmap items. `tests/studio_e2e.py` covers the conventional
PTY flow (19 checks); the palette, backend toggle, symbols outline and LOVE
helpers are unit-tested, and QA-021's context-dependent assertion stays in
the E2E.

## G14.4 - Xmake compatibility

Pending corpus projects and their classification (G12 campaign: 24/30
equivalent), with the class that matters for the next run:

| Project | Class | Cause / next step |
| --- | --- | --- |
| raylib-xmake-starter | **infrastructure** | the libxcb source build needs `python3-xcbgen`; it was missing from the corpus image. Added to `.github/workflows/corpus.yml`; selective run 51473377279 at `397bd48` reports `raylib-xmake-starter xmake=0 luamake=0 equivalent-build` (1/1 equivalent), so the union is 25 of 30 |
| benchbox | Xmake internals | the Boost recipe imports xmake-repo's own `cmake/install.lua`; not a public Xmake gap |
| xmake-template | Xmake internals | the project itself imports Xmake's internal modules (`core.project.config`) |
| AmelieHeinrich_Termina | infrastructure / both-fail | GLFW C sources do not compile in the runner; Xmake fails identically, so this is not a LuaMake incompatibility |
| ttp | both-fail | `tbox dev` is a git-branch version Xmake cannot build either |
| pybind11_xmake | divergent | LuaMake built it and the Xmake side failed in that run; environment, not a LuaMake incompatibility |

No per-project exception was added: the only change here is a general build
dependency of the image. The next campaign must be symmetric and run in
Actions (`workflow_dispatch`, `manifest=corpus/g10_manifest.lua`).

## G14.5 - Distribution preparation

`docs/distribution.md` separates the six tracks and their guarantees:
TermLib conventional, LuaMake conventional, TermLib Native, LuaNC, Interop
SDK and LOVE Native. The conventional candidates were rebuilt from a clean
`git archive` of the final code commit `eb797c0` with `lua tools/dist.lua
package`:

| Archive | Files | SHA-256 |
| --- | ---: | --- |
| `termlib-0.5.0-dev.tar.gz` | 395 | `41fa311874de7aa11d9741b58bcab936caa74c1aa07396f6cde0701d6645f5eb` |
| `luamake-0.5.0-dev.tar.gz` | 76 | `9c573300ec3bbed826b69cda0be0a76efda3f93101cb078606ba8de49cff811b` |

Two consecutive `lua tools/dist.lua package` runs at that extracted commit
were byte-identical. `tools/dist.lua install` into a clean prefix, then
`bin/luamake --version` printed `luamake 0.5.0-dev`; `uninstall` left 0
entries. Earlier `88741fa` produced 393 files
`a7d566de...` and 76 files `a19bf48a...`; intermediate `6aac559` produced 395
files `df844f26...` and 76 files `dc95692e...`; `8cf8ae4` produced
`93ab08af...` and `163d2e51...`; `ba21510` produced `9f8b04fe...` and
`cf1903ba...`; `fcd15c3` produced `5bdfad94...` and `6486bcc7...`; `a55476f` produced `d788ea0b...` and `8b66e186...`. Since `db1cecd` tar modes are normalized independent of the
caller umask and test caches (`__pycache__`, `*.pyc`) are excluded. The
archive includes `docs/`, so any later docs commit changes the bytes: the
hashes belong to the `eb797c0` extraction and are not reused for a later
tree; the release tag must regenerate them. Nothing is published. The native candidate is rebuilt in
CI, and one component's approval is never the ecosystem's.

## G14.6 - Verification of the checkpoint

**Checkpoint `ab7bb60`** (docs-only over `397bd48`, code identical to
`1de14e8`; all runs at this head):

| Check | Run | Result |
| --- | --- | --- |
| G10 integration: four contract modalities, launcher probe (LUA unset) and override, native distribution | 51478937079 | **success**: 22/22 ×4, probe + override PASS |
| matrix ×2 (six Lua families, real terminals, ARM64 glibc/Bionic, Studio E2E) | 51478937037, 51478943539 | **success** |
| Quality lab workflow (suite, corpus quick, inherited findings quick) | 51478943446 | **success** |
| luanc (compiler at the merged G12 checkpoint: units, differential gcc/clang, ASan+UBSan, macOS, cross aarch64, Bionic NDK, distribution, PTY apps) | 51478943475 | **success**, every job incl. `macOS (clang)` (the earlier `397bd48` run 51473376993 had macOS cancelled by the runner; the rerun completed it) |
| Corpus selective (raylib-xmake-starter) | 51473377279 at `397bd48` | **success**, equivalent-build |

Local: TermLib suite 733/733; `test_studio` 27/27.

The next commits are the G14 Studio round (build progress/cancel states,
diagnostics navigation, search options, periodic session save), the QA-021
precondition + ledger, the LOVE toolchain report + distribution checks, and
the symbols E2E, followed by documentation:

| Head | G10 integration | matrix | Quality lab | luanc |
| --- | --- | --- | --- | --- |
| `b60823a` | 51487136347 success | 51487136282 success | 51487142983 success | 51487143096 cancelled (superseded by the next push) |
| `51bf851` (distribution checks, LOVE toolchain) | 51488217245 success | 51488217236 success, 51488224124 success | 51488224054 success | 51488224034 cancelled (superseded by the next push) |
| **`d1a13e0`** (symbols E2E, terminal-safe chords) | 51489335920 success | 51489342078 success, 51489335919 success | 51489342081 success | 51489342074 success |
| **`465793b`** (docs + `test_love` lifecycle fixture over `d1a13e0`) | 51502163337 success | 51502163309 success, 51502169327 success | 51502169272 success | 51502169276 success |

`d1a13e0` was a fully green checkpoint; `465793b` completes the same
required workflows green with docs and the `test_love` fixture added. The
cancellations on the earlier heads are the concurrency cancelling a
superseded run, not failures. The compiler code is unchanged since
`ab7bb60` (`luanc` 51478943475); the `luanc` workflow re-runs at each push.
Local tooling evidence for the new code: `test_studio` 37/37, `test_love`
11/11 (including the love-task refusal fixture), suite 744/744, Studio E2E
19/19 (exit 0).

## G14.7 - Android application prototype (separate portability front)

- No Android emulator CI prototype existed in the repository branches; the
  existing Android evidence was NDK compile-only plus QEMU-user Bionic runs.
- Added a minimal executable prototype in `compiler/interop/android/`:
  NativeActivity APK (`hasCode=false`), NDK clang build of the LuaNC runtime
  + Native SDK adapter + `android_native_app_glue` + LuaNC-generated
  multi-unit AOT C (`lnc_aot_run`), with a C `print` closure logging to
  logcat. APKs were built for `x86_64` and `arm64-v8a` (combined hashes and
  build requirements in `docs/ANDROID_PROTOTYPE.md`).
- Validated in the local Android 14 x86_64 AVD (emulator 37.2.12, headless
  swiftshader): signed APK installed, NativeActivity launched, logcat shows
  `luanc-android-aot-ok`, `sum=55`, `LuaNC Android AOT exit=0`. This proves
  Android application packaging/execution of an AOT LuaNC program, not a
  LÖVE Android build and not physical-device coverage; LÖVE Android
  (SDL/GameActivity/EGL/assets) and a CI emulator job remain next steps.


## G14.8 - Q11 focused independent validation and final candidate CI

Q11 (Quality Lab `feat/quality-lab` `36bd7b5`, pin/workflow `ebbf958`)
validated the final code commit `eb797c0` (docs head `ad5f204`):

| Run | Jobs | Result |
| --- | --- | --- |
| `51597901696` (`profile=q11`) | Q11 core `159479119002`, sanitizers `159479119080`, Studio QA-021 `159479119131`, distribution `159479119182` | **all success** |
| `51597911609` (`profile=love`, `interop_ref=eb797c0`) | LOVE Native authentic engine, L1/L2/L3, video, joystick, portable package (`159479153488`) | **job success** |

Executed summary (full evidence `../TermLib-quality/quality/reports/q11-evidence/`):
ABI 9/9 (`luanc-dynamic-6`, runtime `e15efcb726b4e995`, header
`ce4f032c1d64eb6c`); TermLib suite 752/752; compiler tests 100/100;
differential gcc/clang 40/40 each; dynamic 5/5; cache/ABI 17/17; LuaMake
contract 14/14; Interop gcc/clang 25/25 each; install/relocate 8/8; artifact
audit pass; four contract modalities 22/22; **QA-020 independent probe PASS**
(with `env -u LUA` and masked interpreters, override separate); focused
official strict/dynamic 5 files each: 3 pass (coroutine XPASS), 2 known
(`errors:46`, `gc:122`), 0 NEW; corpus strict 100 checks (92 ok, 0 new,
8 known, 4 fixed) and dynamic 8 (7 ok, 0 new, 1 known); inherited findings
60 checks (57 pass, 3 XPASS QA-003, 0 new); ASan/UBSan Interop 25/25 both
normal and GC stress 50; multistate 2/2; focused sanitized official 2 pass
(coroutine XPASS, closure), 1 known (`errors:46`), 0 NEW; **QA-021 Studio
E2E 3/3, 19/19 checks each** with `lua-language-server 3.19.4` and `clangd`
on PATH; archives reproducible at the `eb797c0` hashes (TermLib 395
`41fa3118...`, LuaMake 76 `9c573300...`) and native distribution check
`native distribution: ok` (uninstall removed 52 files); independent LÖVE
Linux x86-64 L1/L2/L3/video/joystick/portable package pass.
QA-020/021/033/034 corrected with executed evidence; QA-003/035/036 remain
open; `LOVE_NATIVE_STRESS=0` in the lab profile (the 100-run L3 stress is
owner CI).

Integration CI at the docs head `ad5f204` (docs-only over `eb797c0`;
workflows exercised the code added through `eb797c0`):

| Workflow | Run | Result |
| --- | --- | --- |
| G10 integration (push) | `51597178368` | success (4/4: contract, distribution restore/install, native restore/use, Studio E2E repeat) |
| matrix (push / PR) | `51597178296` / `51597186922` | success (all 10 jobs each: Lua 5.1-5.5/LuaJIT, terminals, ARM64 glibc, ARM64 Android Bionic, Studio E2E) |
| luanc-interop (push) | `51597178329` | success (12/12: Linux x86-64 gcc/clang, ASan+UBSan+GC stress, Android NDK, Windows compile + Windows LÖVE, Linux x86-64/ARM64 LÖVE, macOS LÖVE, LuaMake lifecycle, cross aarch64, macOS clang) |
| Quality lab workflow (PR) | `51597186910` | success (CI workflow signal only, not independent acceptance) |
| luanc (PR) | `51597186915` | success (all 14 executed jobs: Lua 5.1-5.5/LuaJIT units, native differential clang+gcc, ASan+UBSan differential, cross aarch64, macOS clang, Android Bionic, distribution clean prefix, TermLib applications PTY; benchmarks/diagnostics skipped by design) |
