# Handoff

Read this first if you continue the work in a new session.

## G9 continuation (last verified run 50996388576, green)

- The G9 block is listed in `docs/CONFORMANCE.md`; the open items are
  QA-003 (intermittent `coroutine.wrap` error object; the stress lives in
  `20_coroutines.lua` and `37_coroutine_errors.lua`), `closure.lua`
  exceeding 300 s natively (`run_official.lua --profile` bisects it by
  line), and the official-suite files that still fail on the documented
  diagnostic format of run-time chunk errors.
- Debug hooks exist since G10 (`f176420` + `3042f5b`): line, count,
  call, return and tail call events, per-thread; `debug.getinfo/getlocal/
  setlocal` accept a thread, and `yield`/`resume` materialize synthetic C
  frames so levels number like PUC. Call-site names come from the
  lowering. Granularity differences are in L-011.
- Official suite at `3e482c5`: 7 files pass plus tpack; the remaining ones
  are listed in `docs/CONFORMANCE.md` (G10 block). `run_official.lua
  --profile` locates a slow file by bisection and `--probe` prints the
  failing statement with its line; both run in the on-demand diagnostics
  job, whose output is an artifact.
- CI triggers: `workflow_dispatch` runs the probe (`run_official.lua
  --probe` on an instrumented copy, stderr only), the valgrind corpus and
  the benchmark campaign. A push whose message contains `[probe]`,
  `[valgrind]` or `[bench]` runs the same steps. A push sent while a run
  of the same concurrency group is being cancelled can be dropped: use
  workflow_dispatch. A run that fails with zero jobs means the workflow
  file was rejected (duplicate keys) - check with a strict YAML load.
- Benchmarks: the last real campaign before the G9 `types` optimization
  is run 50946865094 (1.26x PUC total, 2.0x LuaJIT at -O1); re-run to
  measure the optimization.

## G11 continuation

- Open official-suite files and their root causes are in `docs/CONFORMANCE.md`;
  the diagnostic format (`chunkid:line:` without column/stage) is the main
  shared blocker, the rest are isolated runtime details.
- Native Dynamic compile cost (G11.3): each `load()` miss runs three shell
  layers and two `cc` invocations; the load path does not enable the object
  cache; the `.so` cache is keyed by chunk content, so unique chunks never
  reuse it. There is no phase instrumentation yet: measure before any
  structural change. The `-Bsymbolic` link, per-load environments, closure
  independence, ABI/runtime checks and atomic publishing are invariants.

## Where things are

- Repository worktree: `../TermLib-luanc` (sibling of the main TermLib
  checkout), branch `feat/lua-native-compiler`.
- The main TermLib agent works in the original checkout; never touch its
  working tree, branches or uncommitted changes.
- Project root: `compiler/`. Read `README.md`, `STATUS.md`,
  `ROADMAP.md` and `ARCHITECTURE.md` before changing code.
- Decisions: `docs/decisions.md` (D-###). Limitations:
  `docs/limitations.md` (L-###). Contracts: `docs/contracts.md`.
  Conformance with Lua 5.4: `docs/CONFORMANCE.md`. Research:
  `docs/research.md`.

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

G8 (this branch): conformance and stabilization against PUC Lua 5.4.9.
The finding-by-finding matrix is `docs/CONFORMANCE.md`; headline results
of the last campaign (CI run 50936296155, 14 jobs success + 1 skipped):
- Quality Lab: 17/17 inherited findings pass, differential corpus with
  0 new failures (14 known, 40 fixed), and the official suite runs as a
  diagnostic in dynamic mode.
- The library is complete (math, string.pack/unpack/packsize,
  table.move, os.date('*t')/os.time, os.setlocale, io.tmpfile, warn,
  package.searchpath/cpath) except package.loadlib (Interop) and a
  customizable package.searchers (L-007).
- Reference semantics for sort/unpack/len, gsub/gmatch empty matches,
  __eq/__le, unary metamethod arity, utf8 positions, %q/%p and format
  validation, <close> conformance, located diagnostics and local-slot
  reuse (QA-017).
- GC: an isolated ephemeron trace found a stale constructor temporary,
  now cleared by SETLIST (QA-004); the ASan step runs the differential at
  LUANC_GCSTRESS=1 and is clean.
- Runtime ABI: `lnc_state` gained `gc_mode` and `gc_stepmul` (internal
  fields; the runtime signature check invalidates old dynamic modules).
- Interop: the runtime rooting fixes and the pcall result-aliasing fix
  were cherry-picked from `feat/luanc-interop` with attribution; the SDK
  part stays there.
Still open: QA-003 stability, package.searchers/loadlib, and the
official-suite differences listed by the diagnostic run.

Then the G7 record below.

1. G7 (this branch): the convergence work is committed in small steps.
   Done and verified in CI:
   - G7.0 terminal reads: every read starts with clearerr + errno = 0 like
     the reference, read(0) tests for available input, a float count
     without an exact integer representation is rejected, the numeral
     reader follows 5.4.9's prefix algorithm and ferror returns nil, the
     message and the error number.  A terminal in raw mode (`min 0
     time 1`) reports a timeout as EOF; without the reset, Notes stopped
     processing input after the first timeout.  The PTY regression
     `compiler/tests/io_timeout.py` failed before and passes after; the
     differential program `25_io_read.lua` covers the rest.
   - G7.1 applications: `compiler/tests/build_apps.py` builds the six apps,
     `compiler/tests/pty_apps.py` drives each in a real PTY in both modes
     (start screen, keys after expired reads, resize, quit, exit code,
     termios restoration, process cleanup, Notes persistence, controlled
     errors), and Studio's full tour runs through the native binary
     (`STUDIO_CMD`).  The six-app scenarios pass in both modes in CI.
   - G7.2 LuaMake: the 22-check contract still passes in both modes, and
     the extended scenarios drive the demo package repository (transitive
     packages, lockfile, Lua target), an authenticated remote object cache
     with real reuse counted by compiler invocations, a no-op rebuild with
     zero compiler calls, cancellation and strict-AOT compilation of the
     managed app.
   - G7.3 Bionic: the NDK binaries execute under qemu-aarch64 in CI and
     match the reference (emulated Bionic, not a device).
   - G7.4 Interop/Quality Lab contract: `docs/EXTENSIONS.md` records the
     existing C interface, the proposed userdata/loadlib surface, the ABI
     rules and the regression intake.
   - G7.5 the distribution candidate (`0.1.0-alpha.1`, Linux x86-64) is
     built and installed into a clean prefix by the CI distribution job;
     nothing is released.
   Remaining, in priority order:
   - Studio's full tour is load-sensitive on shared runners (it passed
     natively once); the six-app scenarios are the deterministic gate.
   - G7.6 profiling: the on-demand benchmark job runs the corpus against
     PUC Lua and LuaJIT with medians; a stage profile of types/dce/parse/GC
     still has to be measured there (never on the development host).
   - `package.searchers` is not customizable; the `debug` library is
     partial (getinfo/traceback); dynamic loading is Linux-only.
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
