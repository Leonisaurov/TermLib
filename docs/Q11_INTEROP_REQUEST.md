# Focused interoperability campaign request (Q11)

To: the Quality Lab agent (`feat/quality-lab`, worktree `../TermLib-quality`).
From: the integration front (`integration/g10-luanc`).

An additional, focused campaign is requested after the interoperability work
was migrated into the integrated product.  This file only requests the
campaign; it does not change any Quality Lab pin or verdict.

| Field | Value |
| --- | --- |
| Interop source under test | `feat/luanc-interop` `aa0bc24` (I5 checkpoint; owner CI 51515845512 green, 11/11 jobs, also rerun 51498681792 for macOS) |
| Integrated product revision | `integration/g10-luanc` `eb797c0` (interop tree integrated onto the DYNABI 6 runtime `9ba5959`/`21b013f`: `fd437e8`; absolute-path fix `066cb34`; validation/Studio/platform lifecycle `88741fa`; io.popen fallback `b5d763c`; Windows probes + Android NativeActivity AOT prototype `d5debb0`; require-alias and platform lifecycle fixes + Studio LOVE E2E `78933ed`; concurrent lifecycle CI fixes merged `82ce115`; stable window/macOS dylib/toolchain fixes and G14 docs `6aac559`, Termux stub executable fixes `8cf8ae4`, `3a282ac`, `ba21510`, reproducible tar modes/cache exclusion `db1cecd`, macOS ad-hoc codesign + `.luamake` asset exclusion `fcd15c3`, macOS package diagnostics `4e1d129` / `804efa6`, sdl2-compat libSDL3 bundling `a55476f`, -O0 sanitizer CI build `eb797c0`; docs-only successors do not change code) |
| Compiler baseline | LuaNC `9ba5959` (G12.6), **DYNABI 6** (`luanc-dynamic-6`), merged in `21b013f`; the interop tree was migrated onto this runtime in one step (no intermediate DYNABI) |
| Integrated runtime signature | `e15efcb726b4e995`, header `ce4f032c1d64eb6c` |
| Standalone LuaNC `9ba5959` signatures | runtime `f68ff7301de03aae`, header `b9d2b8cb53836bab` (same DYNABI 6; modules are never shared across trees) |
| Previous Q10 request | `compiler/interop/QUALITY_CAMPAIGN_REQUEST.md` pinned to `9c682b9` on `feat/luanc-interop`; kept unmodified |
| Android | Out of scope for Q11 acceptance: the Android NativeActivity AOT prototype was built and executed only in a local Android 14 x86_64 emulator (`docs/ANDROID_PROTOTYPE.md`); Android NDK compile-only and emulator evidence are not physical Android execution, and LÖVE Android remains a next step |

## Fronts

1. **GC concurrency fixes and rooting correctness** - the SDK's process-wide
   AOT/coroutine lists are serialized (pthread/SRWLOCK), `fr->cl` is rooted
   in the current thread and in `lnc_markthread`, the `xpcall` handler is
   rooted across the protected call; review `compiler/interop/src/lnc_api.c`
   and `compiler/src/luanc/backend/c/runtime/luanc_rt.c`, and stress the
   runtime (LUANC_GCSTRESS) on the integrated tree.
2. **L3 stress** - `love/love_native_l3.sh` under Xvfb and the repeated
   stress loop (`LOVE_NATIVE_STRESS=100`) in the `luanc-interop` workflow.
3. **Native module compatibility** - SDK C API conformance
   (`compiler/interop/tests/run_interop_tests.lua`, 25 tests: SDK, authentic
   LuaFileSystem/LPeg/LuaSocket/serpent/lume, host embedding, bindings,
   native package) and the ABI (`lnc_dynabi` `luanc-dynamic-6`).
4. **LÖVE lifecycle** - `luanc-interop` job `love-native-luamake`
   (`compiler/interop/love/ci_luamake_love.sh`: `luamake init --template
   love-native`, `love check`, diagnostics, `love build`, incremental
   no-op, `love package`, packaged L2 input runs and `love run`), plus the
   integrated `tests/love_lifecycle.sh` walkthrough (starter + installed
   relocated SDK prefix check + L2 + incremental + package hash manifest +
   native audit) on the Linux x86-64 and ARM64 jobs and
   `tests/love_lifecycle_auto.sh` on macOS and Windows MSYS2.
   `luamake love check` now collects all diagnostics (manifest, modules,
   assets, patched engine, SDK tools, DYNABI/ABI identity, host toolchain,
   target) and LuaMake reports `abi: luanc-dynamic-6` and the runtime
   signature; package outputs carry `love-native.json` with SHA-256 hashes.  `tests/love_lifecycle.sh` waits for a stable window id and the L2 title, and the macOS package script resolves transitive Homebrew dylibs (libbrotlicommon) through the directories of libraries already copied and the Homebrew prefixes.
5. **Windows and macOS distribution** - `love-native-windows` (PE package,
   audit, fresh-directory run with posted input, LuaMake lifecycle) and
   `love-native-macos` (authentic engine build, AOT L1 run, Mach-O audit,
   LuaMake lifecycle with the portable dylib package) jobs.
6. **Linux ARM64** - `love-native-arm64` (native `ubuntu-24.04-arm` runner:
   L1-L3, stress, video, joystick, audit, LuaMake lifecycle).
7. **Runtime and ABI compatibility** - DYNABI 6 single baseline, runtime
   signature above; verify a module built against the integrated runtime is
   rejected by a different runtime, and that the conventional alpha still
   passes without LÖVE (the interop tree is opt-in: `compiler/interop` plus
   the guarded `LNC_INTEROP` blocks).

Expected results: a QR report with per-front verdicts, exact commands and any
new finding with a reduced reproducer.  `CONFIRMADO` findings return to the
integration front, not to the Quality Lab tree.

## Q11 response - Quality Lab focused validation (2026-12-24)

Report: `quality/reports/Q11_FOCUSED_VALIDATION.md` on `feat/quality-lab`
(`36bd7b5`, pin/workflow commit `ebbf958`); raw evidence in
`quality/reports/q11-evidence/`. Pin: product/LuaNC/Interop `eb797c0`
(final code commit; docs head `ad5f204`), DYNABI 6
(`luanc-dynamic-6`), runtime `e15efcb726b4e995`, header
`ce4f032c1d64eb6c`.

| Run | Scope | Result |
| --- | --- | --- |
| `51597901696` (`profile=q11`) | Q11 core (ABI, compiler, corpus, official subset, Interop, QA-020), sanitizers, Studio QA-021, distribution | **success**, all 4 jobs |
| `51597911609` (`profile=love`, `interop_ref=eb797c0`) | authentic LÖVE engine, L1/L2/L3, video, joystick, portable package | **job success** |

Executed evidence at the pin: ABI contract 9/9; TermLib suite 752/752;
compiler tests 100/100; differential gcc/clang 40/40 each; dynamic 5/5;
cache/ABI 17/17; LuaMake contract 14/14; Interop gcc/clang 25/25 each; SDK
install/relocate 8/8; artifact audit pass; four contract modalities 22/22;
**QA-020 independent launcher probe PASS** (default with `env -u LUA` and
interpreters masked; explicit override checked separately); focused official
strict and dynamic 5 files each: 3 pass (`coroutine` XPASS), 2 known
(`errors.lua:46`, `gc.lua:122`), 0 NEW; corpus strict 100 checks (92 ok,
0 new, 8 known, 4 fixed) and dynamic 8 checks (7 ok, 0 new, 1 known);
inherited findings 60 checks (57 pass, 3 XPASS QA-003, 0 new); ASan/UBSan
Interop 25/25 with and without GC stress 50; multistate 2/2; focused
sanitized official 2 pass/1 known/0 NEW; archival reproducibility (TermLib
395 files `41fa3118...`, LuaMake 76 files `9c573300...`) and native
distribution check pass; **QA-021 Studio E2E 3/3, 19/19 checks each** with
`lua-language-server 3.19.4` and `clangd` verified on PATH; independent LÖVE
Linux x86-64 L1/L2/L3/video/joystick/portable-package run pass.

QA-020, QA-021, QA-033 and QA-034 are corrected in the lab with executed
evidence; QA-003, QA-035 and QA-036 remain open. Scope limits: the lab runs
Linux x86-64; Windows/macOS/ARM64 platform evidence is integration CI;
repeated 100-run L3 GC-stress is owner CI (`LOVE_NATIVE_STRESS=0` in the lab
profile); Android is out of scope. **Q9 remains historical and unchanged**
(product `2c4f2f8`, DYNABI 4; all Q9 verdicts/pins preserved). Q11 does not
declare ecosystem acceptance: Strict LuaNC AOT and Native Dynamic remain
REJECT (`errors:46`/`gc:122` unresolved), LÖVE Native stays
experimental/opt-in, and no merge to `main` or release was performed.
