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
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_dynamic_tests.lua  # Native Dynamic (Linux)
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_luamake_tests.lua   # LuaMake natively (Linux)
TMPDIR=/tmp/opencode lua5.4 compiler/tests/run_dist_tests.lua      # installable distribution
lua5.4 compiler/tools/dist.lua --out /tmp/opencode/dist-out      # distribution tarball
lua5.4 compiler/tools/luanc.lua compile compiler/examples/hello.lua -o /tmp/opencode/hello
lua5.4 compiler/tools/luanc.lua build luanc.project.lua      # manifests
```

CI: `.github/workflows/luanc.yml` runs on pushes to this branch and on PRs
touching `compiler/**`: unit matrix (Lua 5.1-5.5, LuaJIT), native
differential (gcc/clang), projects, ecosystem snapshots, self-host
(stage 1 + stage 2/3), Native Dynamic (Linux), strict-AOT audit,
-O0/-O2/GC-stress differentials, fuzzing, ASan+UBSan, aarch64 under QEMU
and macOS; an Android NDK job cross-compiles only. Cross runs use
`CC=aarch64-linux-gnu-gcc` and
`LUANC_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu"`.

## State of the implementation (G4)

NC1 (frontend) and NC2 (native backend) done for the implemented subset.
NC3: coroutines on separate C stacks (D-013), weak tables/ephemerons,
`__gc` finalizers, file handles, utf8. NC4: manifests, assets, per-module
separate compilation with cached objects and incremental linking, Native
Dynamic modules (D-014/D-015), static resolution of `load("literal")`
(G4.2) and run-time compilation/loading of dynamic chunks (G4.3, mode
`dynamic`, Linux). NC5: type-driven specialization, DCE, and a real -O2
(copy propagation + CSE). NC8: stage 2 reached - a natively compiled
compiler rebuilds itself byte-identically and the native CLI compiles
working programs. NC6/NC7 partial (see ROADMAP). G4.4: LuaMake runs
natively (dynamic mode) and builds real C projects.

The differential corpus (`compiler/tests/differential/`) is the
compatibility oracle: add a program there before/with every semantic fix.

## Next steps, in order

1. G5 progress (this branch): the native toolchain is proven end to end
   (Native Dynamic on the native CLI with no interpreter, automated
   native LuaMake compared against the reference, a distribution installed
   into a clean prefix), the dynamic cache identity is content-based with
   runtime/ABI checks, and all six TermLib applications compile natively.
   Remaining G5 work, in priority order:
   - LuaMake validation corpus beyond build/list/graph/run/install:
     test targets, package resolution, lockfiles, local packages, a demo
     repository, cancellation (compare each with reference LuaMake).
   - Diagnostics (G5.7): `debug` library, `debug.traceback`, native stack
     traces with file/line/function names, coroutine traces, source maps.
   - Performance (G5.6): the per-stage profile is in
     `benchmarks/README.md` (types and dce dominate); measure and optimize
     one stage at a time, never trading semantics or memory for time.
   - Portability (G5.8): Android/Bionic executed in CI (needs the Termux
     Docker/QEMU infrastructure of the main agent), macOS dynamic loading,
     Windows fibers/runtime on a real toolchain.
   - Native Dynamic tail (G5.4): `package.path` search in dynamic mode,
     dynamic `require`, unloading policy (none: L-035).
2. Close the `compile` benchmark gap: the per-stage profile is in
   `benchmarks/README.md`; allocations are dominated by tables, closures
   and upvalue cells - measure before optimizing.
3. NC5 continuation: inlining, unboxing, loop optimization; keep -O2
   verified by the differential at -O2 and GC stress.
4. Runtime tail: `debug` library/stack traces, recursion depth (L-033).
   Windows remains unvalidated (no MSVC audit, fibers written but not run).
5. NC4 tail: distribution of libraries, C modules, general userdata
   (D-015).
6. Keep `STATUS.md` and `ROADMAP.md` current at every checkpoint and
   commit small verified steps.
