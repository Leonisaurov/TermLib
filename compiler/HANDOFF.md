# Handoff

Read this first if you continue the work in a new session.

## Where things are

- Repository worktree: `../TermLib-luanc` (sibling of the main TermLib
  checkout), branch `feat/lua-native-compiler`.
- The main TermLib agent works in the original checkout; never touch its
  working tree, branches or uncommitted changes.
- Project root: `compiler/`. Read `README.md`, `STATUS.md`,
  `ROADMAP.md` and `ARCHITECTURE.md` before changing code.
- Decisions: `docs/decisions.md` (D-###). Limitations:
  `docs/limitations.md` (L-###). Contracts: `docs/contracts.md`.
  Research: `docs/research.md`.

## Environment

- Lua hosts available locally: `lua` (5.5.1), `lua5.4`, `lua5.5`,
  `luajit`. The compiler must stay compatible with 5.1-5.5 hosts.
- C toolchains: `gcc`, `clang`, `make`.
- Target language of the compiler: Lua 5.4 semantics.
- Prefer `TMPDIR=/tmp/opencode` for local builds.
- `LUANC_OPTIMIZE` selects the optimization level of the test runners,
  `LUANC_GCSTRESS=N` forces a full GC every N allocations (root bugs),
  `LUANC_RUNTIME_DIR` overrides the C runtime location,
  `LUANC_COSTACK` (KiB) sets each coroutine's C stack.
- Heavy work (full architecture matrix, QEMU, sanitizer campaigns,
  long fuzzing) belongs to CI, not the local machine: no QEMU locally.

## Commands

```sh
cd ../TermLib-luanc
lua5.4 compiler/tests/run_tests.lua            # unit tests
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_differential.lua
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_project_tests.lua
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_ecosystem_tests.lua
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_selfhost.lua    # includes stage 2/3
lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua -o /tmp/opencode/hello
lua5.4 compiler/tools/luanc.lua build luanc.project.lua      # manifests
```

CI: `.github/workflows/luanc.yml` runs on pushes to this branch and on PRs
touching `compiler/**`: unit matrix (Lua 5.1-5.5, LuaJIT), native
differential (gcc/clang), projects, ecosystem snapshots, self-host
(stage 1 + stage 2/3), strict-AOT audit, -O0/-O2/GC-stress differentials,
fuzzing, ASan+UBSan, aarch64 under QEMU and macOS; an Android NDK job
cross-compiles only. Cross runs use `CC=aarch64-linux-gnu-gcc` and
`LUANC_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu"`.

## State of the implementation (G3)

NC1 (frontend) and NC2 (native backend) done for the implemented subset.
NC3: coroutines on separate C stacks (D-013), weak tables/ephemerons,
`__gc` finalizers, file handles, utf8. NC4: manifests, assets,
per-module separate compilation with cached objects and incremental
linking. NC5: type-driven specialization, DCE, and a real -O2 (copy
propagation + CSE). NC8: stage 2 reached - a natively compiled compiler
rebuilds itself byte-identically and the native CLI compiles working
programs. NC6/NC7 partial (see ROADMAP).

The differential corpus (`compiler/tests/differential/`) is the
compatibility oracle: add a program there before/with every semantic fix.

## Next steps, in order

1. Close the `compile` benchmark gap (native ~0.56x of PUC Lua): the
   profile points at table lookups and GC pauses, and every compiler
   stage is ~2x slower per operation - measure before optimizing.
2. NC5 continuation: inlining, unboxing, loop optimization; keep -O2
   verified by the differential at -O2 and GC stress.
3. Runtime tail: `debug` library/stack traces, `load` static resolution
   (compile literal chunks ahead of time), recursion depth (L-033).
   Windows remains unvalidated (no MSVC audit, fibers written but not run).
4. NC4 tail: distribution of libraries, C modules.
5. Real projects: luamake compiles natively but cannot run because it
   loads xmake.lua at run time (strict load contract). Static resolution
   of project files would unlock it.
6. Keep `STATUS.md` and `ROADMAP.md` current at every checkpoint and
   commit small verified steps.
