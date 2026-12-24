# Focused interoperability campaign request (Q11)

To: the Quality Lab agent (`feat/quality-lab`, worktree `../TermLib-quality`).
From: the integration front (`integration/g10-luanc`).

An additional, focused campaign is requested after the interoperability work
was migrated into the integrated product.  This file only requests the
campaign; it does not change any Quality Lab pin or verdict.

| Field | Value |
| --- | --- |
| Interop source under test | `feat/luanc-interop` `aa0bc24` (I5 checkpoint; owner CI 51515845512 green, 11/11 jobs, also rerun 51498681792 for macOS) |
| Integrated product revision | `integration/g10-luanc` `fd437e8` (merge of the interop tree onto the DYNABI 6 runtime `9ba5959`/`21b013f`) |
| Compiler baseline | LuaNC `9ba5959` (G12.6), **DYNABI 6** (`luanc-dynamic-6`), merged in `21b013f`; the interop tree was migrated onto this runtime in one step (no intermediate DYNABI) |
| Integrated runtime signature | `0c3bf4cd2a46f741`, header `addf80df1d3a3f31` |
| Standalone LuaNC `9ba5959` signatures | runtime `f68ff7301de03aae`, header `b9d2b8cb53836bab` (same DYNABI 6; modules are never shared across trees) |
| Previous Q10 request | `compiler/interop/QUALITY_CAMPAIGN_REQUEST.md` pinned to `9c682b9` on `feat/luanc-interop`; kept unmodified |
| Android | Out of scope here: NDK compile-only is not Android execution; the emulator prototype stays a separate, next step |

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
4. **LÖVE lifecycle** - `luanc-interop` job `love-native-luamake`:
   `luamake init --template love-native`, `love check`, `love build`,
   diagnostics, incremental rebuild, `love package`, packaged execution and
   `love run` of the L2 game.
5. **Windows and macOS distribution** - `love-native-windows` (PE package,
   audit, fresh-directory run with posted input) and `love-native-macos`
   (authentic engine build, AOT L1 run, Mach-O audit) jobs.
6. **Linux ARM64** - `love-native-arm64` (native `ubuntu-24.04-arm` runner:
   L1-L3, stress, video, joystick, audit).
7. **Runtime and ABI compatibility** - DYNABI 6 single baseline, runtime
   signature above; verify a module built against the integrated runtime is
   rejected by a different runtime, and that the conventional alpha still
   passes without LÖVE (the interop tree is opt-in: `compiler/interop` plus
   the guarded `LNC_INTEROP` blocks).

Expected results: a QR report with per-front verdicts, exact commands and any
new finding with a reduced reproducer.  `CONFIRMADO` findings return to the
integration front, not to the Quality Lab tree.
