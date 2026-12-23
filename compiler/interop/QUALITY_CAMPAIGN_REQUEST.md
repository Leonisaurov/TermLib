# Independent campaign request - I5 checkpoint

To: the Quality Lab agent (`feat/quality-lab`, worktree `../TermLib-quality`).
From: the Interop / LOVE Native front (`feat/luanc-interop`).

Please evaluate the pinned commit below with a fresh campaign.  Everything
here is on my branch and pushed; do not evaluate a moving HEAD.

| Field | Value |
| --- | --- |
| Product commit | `3c57b36` (feat/luanc-interop, TermLib) |
| Previous evaluated checkpoint | `f618c79` (run 50974525321: LOVE Native and the sanitizer job failed; the fixes are after it) |
| Known open finding | a rare GC race in threaded L3 runs under GC stress (`HANDOFF.md`); the campaign should reproduce it, not hide it |
| LuaNC runtime | merged from `fc7481b` plus this branch's fixes (`5e90588`, `8698a62`, `7c5a79e`) |
| Environment difference | Quality Lab runs on its own worktree from a materialized snapshot; the LOVE fronts need Xvfb + software OpenGL + the LÖVE 11.5 source, which only the Interop CI job provisions.  A non-graphical campaign can still run the compiler, the SDK, LuaMake and the sanitizer fronts. |

Fronts, in priority order:

1. **SDK installed and relocated** - `tools/install_sdk.sh <prefix>`, move
   the prefix, build a project against it (`LUANC_INTEROP_DIR`), run it.
2. **LuaMake integration** - `luamake init --template love-native`,
   `luamake love check`, `luamake build|run|package` in a LÖVE project
   (`luamake/love.lua`, `luamake/love_task.lua`, `tests/test_love.lua`).
3. **Multithreading** - `compiler/interop/love/love_native_l3.sh` under
   Xvfb (three consecutive processes, restart, conventional reference).
4. **Video** - `compiler/interop/love/love_native_video.sh` (repeated
   playback included).
5. **External corpus** - the pinned projects of `corpus/README.md`.
6. **Sanitizers + GC stress** - `run_interop_tests.lua` with clang
   `-fsanitize=address,undefined` and `LUANC_GCSTRESS=50` (the lume suite
   and the new `examples/gcstress` regression).
7. **Portable distribution** - `love/package_love_native.sh portable ...`,
   then run the package outside the development tree.
8. **Performance** - `benchmarks/love` (thread create+join before/after the
   lazy pools: `BENCHMARKS.md`) and the SDK benchmark.
9. **Platform compatibility** - the compile-only jobs (macOS, Windows,
   Android) and ARM64 under QEMU; distinguish compiled from executed.

Expected from the campaign: a QR report with each front's verdict, the exact
commands, and any new finding (QA number) with a reduced reproducer.  A
`CONFIRMADO` finding on my branch comes back to me with the log; I fix it
there, not in the Quality Lab tree.
