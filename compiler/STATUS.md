# LuaNC status

Updated for branch `feat/lua-native-compiler` in the independent worktree
`../TermLib-luanc`. See `git log` for the exact HEAD; this file describes
what is verified today, not a promise.

**LuaNC multilevel interpreter captures** (dedicated branch
`feat/luanc-ir-multilevel-captures`, based on
`e6b38daec08d1b3701821152d9afc0d6141c5565`): LNCIR1 supports validated
lexical capture chains through depth 8, including shared parent-upvalue cells
and fixed-argument register setup; depth-9 and malformed nested descriptors
fail before effects. Official PUC Lua 5.4.9 generated-host tests passed normal
and full `LUANC_GCSTRESS=1`; the C/JIT harness passed 7/7 in both modes,
including malformed grandchild capture rejection, 23 direct JIT programs and
15 malformed blobs. Focused vararg/open-result C checks passed normal and
stress. Strict AOT audit passed with no Lua VM or opcode dispatch. Exact code
commit `cc7893b654aa2d3fc7c2465f666b0d5791d8c59c` passed x86-64 CI run
`52440583470` and native ARM64 Termux PRoot CI run `52440583546`. ARM used
Termux Lua 5.4.9, clang 21.1.8 targeting `aarch64-unknown-linux-android24`,
and `/system/bin/linker64` on a Linux aarch64 runner with forced PRoot; the
Termux Runtime source was pinned at `0317fa618432d7350f2f2d7a4bc941144cde5643`.
This is not physical-device or SELinux sandbox qualification. Next semantic
milestone: general variable-result calls beyond the existing final-return
suffix.

**G14 stabilization, performance and portability checkpoint** (branch
`feat/lua-native-compiler`): the direct x86-64 Native Dynamic JIT is
hardened (closure-credit GC race fix, validated blob metadata/fixups, W^X
mapping, executable lifetime tests) and optimized (cached encodings/call
templates/prologues, r12/r13 bases, lightweight small-function `-O1`
tier, faster lexer/parser/lowering/verifier).  The persistent chunk cache
is bounded by `LUANC_DYNCACHE_BUDGET` (default 16 MiB; 0 = memory-only)
with one-time oversized-cache pruning and lock-free admission (no churn): official `constructs.lua` now completes `OK` in
256 s (293 s before no-churn cache admission; previous checkpoint 575 s)
with peak RSS 103 MB and peak cache 16.2 MB / 4,082 files (2,041 `.so` entries vs ~1.6 GB /
205,198 `.so` / 355,749 files).  An
AArch64 direct backend shares the IR/metadata/helper ABI and is validated
by the embedded-blob QEMU harness (23 programs, malformed blobs,
multi-state, GC lifecycle; NDK static Bionic and x64 4/4 each).  CI run
`51665295924` at `f75dd7a` passed all 15 jobs including macOS (clang)
(`benchmarks` skipped on demand): unit matrix, differential gcc/clang,
ASan+UBSan, distribution, QEMU aarch64, Android Bionic + direct AArch64
JIT harness, TermLib PTY apps, diagnostics; `official-long` has `gc` and
`locals` PASS and `constructs` exit 0/OK (adapter `PASS_STDOUT_DIFF` only
on the random printed `_ENV.GLOB1` value). A follow-up fastlib fix makes
run-time `load` reject a leading `#` (not a shebang; `literals.lua`
PASSes locally). Binary chunk compatibility (LNCBIN1 and PUC 5.4 bytecode, metadata/stripped/env/
varargs/reader/mode/malformed) matches PUC stdout in a differential
fixture. `DYNABI` is now `luanc-dynamic-7` for the per-state runtime
load-policy field; rebuild dynamic modules/fastlibs (LNCJIT1 blob version 3).
Native Dynamic remains the default; Disabled guards `load`/`loadfile`/`dofile`
and filesystem `require` before reading source, while preloaded modules remain
available. Interpreter selection is rejected. Verified
locally: unit 98/98, differential 40/40, project 2/2, dynamic 7/7
(7/7 under LUANC_GCSTRESS=200), dynamic cache 19/19 (budget tests
included), distribution 12/12, JIT harness x64 4/4 and arm64/QEMU 4/4,
sanitized clang ASan+UBSan JIT harness 4/4, strict `aot_audit.lua`
passes.  Official `calls`/`locals`/`gc` PASS and `errors` remains
`PASS_STDOUT_DIFF` only on the implementation-defined L-033 recursion
count line.  The G13/G12.6/G9/G10/G11 blocks below are historical
snapshots.

**G12.6 checkpoint** (local validation at `02223a0` + the G12.6 changes;
CI run `51501693144` at `9ba5959`: 16/16 jobs success, long gc/locals PASS
and constructs TIMEOUT, probe coroutine PASS, dynprofile 50.8 ms/miss
native): error handlers at the error point
(recursion, close unwinding, xpcall validation), uniform C frames and
reference traceback names/tail calls, close naming/invalid-metamethod
errors, wrap-close, GC step/close/weak-resurrection conformance, DCE
preserving active local stores, C library argument-error naming like
`luaL_argerror`, `DYNABI` 6 (runtime signature C helper, ~76-127 ms per
unique dynamic chunk with native CLI + `LUANC_DYNLINK=ld`, warm cache
~0.03-0.04 ms).
Differential 40/40, unit 98/98, dynamic 5/5, dynamic-cache 17/17,
targeted ASan/UBSan clean, official `locals` passes with the native CLI +
`ld` in the long budget, `coroutine` passes in dynamic mode, `errors`
reaches only the `string.dump` boundary,
official `gc` passes in the 900 s long-budget run (646 s last, 651-734 s
across host states), and
`constructs` is cost-bound (L-038).  The G9/G10/G11 blocks below are
historical snapshots.

**G9 block verified** by CI run 50996388576 (14 jobs success + 1 skipped
by design, HEAD 57b5bb5): the fixes listed in `docs/CONFORMANCE.md` under
"G9 block" (utf8.char, load environments, gmatch init, tostring arity,
goto/labels, const upvalues, debug library, package.searchers, lexer and
arithmetic messages, chunk-name rendering, xpcall handler errors, GC
use-after-frees, separate-compilation name arrays, the faster types pass).
Still open: QA-003 (intermittent coroutine error object - its
deterministic reproducer, a wrap whose call discards its results, now
passes), `closure.lua` exceeding 300 s natively, and the official-suite
differences caused by the documented diagnostic format.
Debug hooks (line, count, call, return, tail call), `debug.getinfo/
getlocal/setlocal` on suspended threads and `debug.upvalueid/upvaluejoin`
landed after that run: validated by the green run on `5dd8f4a`
(`51017353986`).

## What works today

- Full Lua 5.4 syntax: lexer + parser + AST (all grammar constructs).
- Scope resolution with `_ENV`, shadowing, upvalue capture chains,
  `<const>` enforcement and vararg rules.
- IR: slot-based CFG per function, verifier (hard gate), deterministic
  dumps, type inference, `--explain`.
- C backend: direct C code per IR operation, no dispatch loop.
- Native runtime in C: tagged values, int64/double semantics, strings,
  tables, closures/cells, metatables, protected calls, mark-and-sweep GC.
- Native executables on Linux x86-64 (gcc and clang).
- Multi-module projects: static `require("literal")` graph, `package.loaded`,
  cached modules and circular-require detection; project manifests
  (`luanc.project.lua`) with several module roots (`roots`), statically
  included assets and a reproducible whole-artifact cache.
- `luanc run <file> [args...]`: compile with the artifact cache, execute
  with `arg[0]` set to the script and forward the exit code - the Lua
  toolchain entry a build system can put in `LUA` (docs/ECOSYSTEM.md).
- Real TermLib applications compile natively (Notes, DB Explorer, Log
  Viewer, Files, Monitor, Studio) through generated manifests
  (docs/ECOSYSTEM.md), and an interactive PTY suite drives all six of them
  side by side with their interpreted versions: start screen, keys after
  expired terminal reads, resize, quit, exit code, termios restoration and
  process cleanup (compiler/tests/pty_apps.py); Studio's full end-to-end
  tour also runs against the native binary (tests/studio_e2e.py with
  STUDIO_CMD).
- Terminal reads start from a clean stream state like the reference
  (clearerr + errno per read): a raw terminal with `min 0 time 1` reports a
  timeout as EOF, and without the reset every later read returned nil.  The
  same audit matched the reference for read(0), multiple formats, partial
  reads, fractional counts, numeral prefixes, pipes, io.lines and read
  errors (nil, message, errno).
- Standard library: base, string (patterns and
  pack/packsize/unpack), table (move, the reference sort), math (complete,
  including the trigonometric functions and modf/ult), os
  (clock/time/date with *t/getenv/exit/remove/rename/tmpname/difftime/
  execute/setlocale), io with file handles (open/close/read/write/lines/
  seek/flush/input/output/type/tmpfile/popen and the standard streams),
  utf8, coroutine, debug (getinfo/traceback/getregistry/hooks/upvalues/
  userdata stubs) and warn.  Every library is an
  entry of package.loaded (require("math") works); package.path, cpath,
  searchpath and config exist.  package.loadlib (Interop) and a
  customizable package.searchers are the documented gaps (L-007, L-020).
  docs/CONFORMANCE.md tracks the conformance with Lua 5.4 finding by
  finding.
- Weak tables (`__mode` keys/values) and ephemerons in the GC;
  `__gc` finalizers (reverse order, resurrection, weak interaction, state
  close, errors swallowed); `LUANC_GCSTRESS=N` for root-stress testing.
- `package` table (`config`, `loaded` and `preload` sharing the real
  `require` state); explicit strict-mode contract for `load`, `loadfile`,
  `dofile` and `string.dump`.
- Static resolution of `load("literal")` (G4.2): the chunk is compiled
  ahead of time into native closures when the program never rebinds the
  global `load`, preserving `_ENV`, evaluation time, independent closures,
  varargs, multiple returns and syntax errors as nil-plus-message.
- Native Dynamic (G4.3/G13, mode `dynamic`, Linux x86-64): unresolvable
  `load`/`loadfile`/`dofile` chunks and PUC 5.4 binary chunks are compiled
  in process by a cached fast compiler and emitted as x86-64 machine code
  (`LNCJIT1` blobs mapped by the runtime, unmapped when unreachable),
  executing in the same state (one heap, GC, globals and closures).
  `string.dump` emits `LNCBIN1` snapshots that `load` recompiles natively;
  raw source chunks are main functions with an `_ENV` upvalue like the
  reference.  The content-hashed, atomically published cache stays private
  and refuses mismatched ABI/runtime signatures; the C-toolchain shared
  module path is a fallback on other platforms (D-014).
- Coroutines on separate C stacks with per-thread execution state
  (D-013): create/resume/yield/wrap/running/status/isyieldable/close,
  differentially tested (nested yields, pcall/xpcall, errors, closing,
  GC of unreachable threads and cycles, non-yieldable boundaries).
- Installable distribution (G5.9, version `0.1.0-alpha.1`):
  `compiler/tools/dist.lua` builds a prefix tree with the native CLI, the
  C runtime sources and headers, the compiler library sources, examples,
  documentation, ABI/version information, a file manifest and SHA-256
  checksums (deterministic tarball), and `docs/INSTALL.md` documents
  install and uninstall.  The installed CLI finds its runtime relative to
  itself (no checkout path or environment variable needed) and is
  relocatable.

## Evidence (commands and results)

- `lua5.4 compiler/tests/run_tests.lua` -> 98 passed, 0 failed.
- Same suite on LuaJIT -> verified in CI (host matrix 5.1-5.5 + LuaJIT).
- `lua5.4 compiler/tests/run_differential.lua` (compiles each program and
  compares stdout + exit code with lua5.4) -> 40 passed, 0 failed
  (including `40_error_handler`: xpcall handlers/tracebacks, error levels,
  close unwind, tail-called C, setuservalue, constant-local debug values,
  reader errors):
  values, arithmetic edges, control flow, functions (tail calls), tables,
  strings, metatables, errors, GC/cycles, multiple results (including
  thousands of results through calls, constructors, pcall and tail
  chains), goto, closures, string patterns, `<close>` (order, error
  unwinding, failing `__close`, xpcall, break/goto, generic for,
  captured variables, non-closable values), file handles + utf8 + os,
  binary strings with embedded zeros, weak tables/ephemerons, coroutines
  (nested suspension, pcall/xpcall, errors, close, states, shared
  closures, GC of threads and cycles, yield limits), and finalizers
  (order, resurrection, weak interaction, errors, close), and io.read
  (zero counts, multiple formats, partial reads at EOF, pipes, io.lines
  with formats, fractional counts and read errors).
- `python3 compiler/tests/io_timeout.py` -> ok: the regression that failed
  before G7.0 (three expired reads followed by typed input in a real PTY)
  now reads the input natively, matching the reference.
- `python3 compiler/tests/pty_apps.py --app <app> --reference` -> all six
  applications pass the PTY scenario under the reference interpreter
  (Notes, Files, Monitor, DB Explorer, Log Viewer, Studio); the native
  runs are the CI job `termlib-apps`, and there both modes pass for all
  six: rendered start screen, keys after several expired terminal reads,
  resize without wedging, quit key, exit code 0, original termios
  attributes, no surviving process; Notes saves a note and finds it when
  reopened; Log Viewer and DB Explorer report a missing file as a
  controlled error.
- Android/Bionic ARM64 in CI (`cross-android` job): the NDK-built binaries
  of `hello`, `20_coroutines` and `13_patterns` execute under
  `qemu-aarch64` and their stdout and exit code match the reference.  This
  is emulated Bionic (Android's libc), not an Android device or emulator.
- Studio's complete end-to-end tour through the native binary (the tour of
  `tests/studio_e2e.py` with `STUDIO_CMD`): passed 18/18 checks once
  (CI run 50759651242); it is a long chain of timed stages against a live
  editor and stays load-sensitive on shared runners (the reference tour is
  flaky there too), so the CI step is diagnostic with one retry while the
  six-app scenarios are the gate.
- `lua5.4 compiler/tests/run_ecosystem_tests.lua` -> 6 passed, 0 failed:
  genuine unmodified TermLib modules (luamake sha256/semver, termlib
  ansi/style/size/json) compiled from source and exercised by drivers
  whose output matches the reference interpreter.
- `lua5.4 compiler/tests/run_selfhost.lua` -> 16 passed, 0 failed: the
  authentic lexer, parser, verifier (frontend + resolver + lowering), the
  whole frontend + optimizer + C generator, a natively compiled compiler
  that compiles and runs programs end to end, and stage 2/3: a native
  compiler rebuilds itself (stage2 and stage3 are byte-identical, emit
  the same C and compile working programs), and the real distribution CLI
  (`tools/luanc.lua`) rebuilt by itself is byte-identical to a second
  rebuild and compiles working programs, with no Lua interpreter in PATH
  for any native stage (every stage also checks exit code 0, the stderr
  confirmation and a valid executable image). All produce byte-identical
  output to the interpreted versions.
- `lua5.4 compiler/tests/run_dynamic_tests.lua` -> 5 passed, 0 failed:
  a natively compiled program loads non-literal chunks at run time through
  the in-process fast compiler (native x86-64 JIT), and its output matches
  the interpreter (shared globals, upvalue closures, coroutines, varargs,
  errors, syntax errors as nil plus message, GC of loaded code, reader
  functions, raw-load `_ENV`/metadata, custom `string.dump` snapshots and
  PUC 5.4 binary chunks).  The cold run builds the fast compiler once
  through the compiler CLI wrapper (no per-chunk compiler invocation), the
  warm run reuses both caches, a corrupted cached blob is rejected by its
  full content hash and rebuilt in process, and a loaded JIT chunk adds
  0.1 KB of Lua heap and 48.0 KB of RSS after the compiler is warmed (JIT
  program mappings are unmapped when their last closure is swept).  Every
  Lua interpreter is shadowed by a failing shim (G5.1).
- `lua5.4 compiler/tests/run_luamake_tests.lua` -> 4 passed, 0 failed:
  LuaMake, compiled natively by LuaNC in dynamic mode, loads a pinned
  LuaMake revision (vendored, provenance recorded) and runs build,
  no-op rebuild, list, graph, run, install, uninstall, clean and rebuild on
  a real C project; exit codes, stdout/stderr (paths normalized), produced
  file trees and the produced program all match the reference LuaMake on
  PUC Lua, with no Lua interpreter in PATH, and a second pass reuses the
  dynamic cache.
- `lua5.4 compiler/tests/run_dynamic_cache_tests.lua` -> 17 passed, 0
  failed: cold fastlib build and warm cache reuse, compiler-content
  invalidation at the same path, corrupted/missing-checksum blob rejected
  and rebuilt in process, interrupted build converging to a consistent
  cache, four concurrent builds sharing one cold cache, a group/world-
  writable cache directory refused, spaces/quotes cache path, and runtime
  and ABI mismatches refused with a clear error instead of loading a
  mismatched module.
- `lua5.4 compiler/tests/run_luamake_contract_tests.lua` -> 14 passed, 0
  failed: the 22-check LuaMake functional contract of the main repository
  (vendored at G9-Final, only the CLI invocation adapted) passes both with
  the reference LuaMake on PUC Lua and with the LuaMake compiled by LuaNC,
  which runs with no Lua interpreter (failing shims) - xmake.lua with
  includes and hooks, build, run, test, install/uninstall, packages,
  transitive resolution and incremental builds.  The same checks pass in
  both modes.  The extended scenarios (G7.2) add: the demo package
  repository of this checkout with its transitive packages, lockfile and a
  Lua target (reference and native, identical output); strict-AOT
  compilation of the managed application through a manifest, which prints
  exactly what the LuaMake launcher printed; an authenticated remote object
  cache that really serves a rebuild with an empty local cache (zero
  compiler invocations), rejects a wrong shared secret and recompiles; a
  no-op rebuild with zero compiler invocations; and a Ctrl-C of a running
  target that leaves no process behind.
- `lua5.4 compiler/tests/run_dist_tests.lua` -> 10 passed, 0 failed:
  the distribution tarball is built, extracted into a clean prefix outside
  the checkout, its checksums verify, and - with no Lua interpreter in
  PATH and no `LUANC_RUNTIME_DIR` - the installed CLI reports its version,
  compiles and runs a standalone program and a manifest project (matching
  the interpreter), loads code dynamically with a reused cache, rebuilds
  itself from the installed sources, drives a native LuaMake, and
  uninstalls completely through its manifest.
- `lua5.4 compiler/tools/selfhost_audit.lua` -> the compiler library has
  no runtime gaps (tools/tests may use host-only io.popen/package.path).
- `lua5.4 compiler/tools/aot_audit.lua` -> strict-AOT audit passed (no Lua
  library or VM symbols, no opcode dispatch in the generated C, no source
  embedded, correct output from an empty environment, compiled functions
  present in the disassembly).
- `lua5.4 compiler/tests/run_project_tests.lua` -> 2 passed, 0 failed:
  a five-module project (shared modules, module functions, closures kept
  across requires) and a circular-require project whose failure mode
  matches the reference on stdout and exit code.
- `compiler/examples/hello.lua` compiled and executed: prints
  `hello, LuaNC` like the interpreter.
- GitHub Actions run 50685122363 (branch `feat/lua-native-compiler`,
  `.github/workflows/luanc.yml`, G5 close at `34a754e`): all 13 jobs
  passed, including the distribution and Native Dynamic jobs.  The G4
  close below ran 12 jobs (the distribution job was added in G5).
- GitHub Actions run 50608283215 (branch `feat/lua-native-compiler`,
  `.github/workflows/luanc.yml`, G4 close at `fb8214c`): all 12 jobs
  passed - unit tests on Lua 5.1.5/5.2.4/5.3.6/5.4.9/5.5.1/LuaJIT,
  native differential with gcc and clang, ASan+UBSan differential,
  aarch64 cross execution under QEMU user emulation, macOS running the
  suite, and an Android NDK job that only cross-compiles.  The aarch64
  result is GNU/Linux ARM64 emulated, not hardware and not Android.
- LuaMake compiled natively (dynamic mode, G4.4) builds a real C project
  (static library, dependent binary, includes) from `xmake.lua`, does a
  no-op incremental rebuild, cleans, rebuilds, and the produced program
  runs; the same project built by the reference LuaMake behaves the same.

## Performance

Measured in CI (run 50946865094, commit 9d0ae2c, 4-CPU runner, gcc 15,
median of 3 runs; artifacts `benchmark-report` and the two stage
profiles). At -O1, native time relative to PUC 5.4 (below 1 = faster):
fib 1.37x, loop 2.04x, table 0.97x, string 1.06x, closures 1.03x,
concat 0.78x, gc 0.76x, coroutines 1.96x, parse 1.15x, compile 1.59x,
files 0.97x. Total: 1.26x PUC and 2.0x LuaJIT. -O0 is 2-4x slower than
PUC and is not a delivery configuration. Compiling to machine code does
not by itself beat LuaJIT; the corpus says otherwise and is reported as
measured.

Per-stage profile of the compiler workload (`benchmarks/profile.lua`, 8
iterations, 17328 instructions), interpreted vs native in ms: parse
74.3/132.0, resolve 10.9/21.1, lower 38.8/60.0, verify 50.8/87.7, fold
23.2/43.2, types 136.8/204.9, dce 103.5/190.7, total 438.4/739.7.  The
natively compiled compiler is slower than PUC on this workload: the
generated code executes dynamic operations through runtime helpers,
while PUC's bytecode VM is highly tuned for exactly this mix.  The
bottlenecks to attack, in order, are types, dce and parse.

The `types` dataflow was rewritten in G9 (precomputed successors, an
O(1) worklist and no per-instruction closure).  Measured again in CI
(run 51003199374, commit bf0c08d, same workload): types 31.5/46.9 ms
interpreted/native (was 136.8/204.9, 4.3x less on the interpreter),
total 330.8/529.9 ms (was 438.4/739.7, 24% less), and the native
process retains 1473KB after a collection instead of 2943KB.  On the
benchmark corpus at -O1 the total went from 1693.6 to 1611.2 ms, driven
by the compiler-running bench (`compile` 767.1 -> 591.9 ms); `closures`
moved the other way (435.0 -> 534.5 ms) and is an open regression to
profile, while the reference itself varies between runs (1346.7 vs
1225.7 ms total), so the ratio is noisier than the per-bench times.

The benchmarks job runs on demand: `workflow_dispatch` (once this
workflow is on the default branch) or a push whose message contains
`[bench]`.

## Alpha candidate

- Version `0.1.0-alpha.1` (`driver.VERSION`), target Linux x86-64.
- Artifact: `luanc-0.1.0-alpha.1-linux-x86_64.tar.gz`, built by the CI
  distribution job (`compiler/tools/dist.lua`) with the native CLI, the
  `luanc-run` launcher, the C runtime sources and headers, the compiler
  library, examples, documentation, ABI/version information, a file
  manifest and SHA-256 checksums.
- Verified by installing into a clean prefix and exercising every
  capability (`run_dist_tests.lua`, see Evidence): the installed CLI needs
  no checkout path, no `LUANC_RUNTIME_DIR` and no Lua interpreter.
- Levels, never mixed: Linux x86-64 validated; macOS executed in CI;
  Linux ARM64 (GNU) executed under QEMU in CI; Android/Bionic ARM64
  executed under QEMU in CI (not a device); Windows not validated.
- Not published: a release needs the owner's authorization.

## Platforms
| Platform | Compiled | Executed | Validated |
| --- | --- | --- | --- |
| Linux x86-64 (gcc, clang) | yes | yes | yes (differential corpus) |
| Linux ARM64 (GNU) | CI workflow | CI (qemu) | yes, emulated (CI) |
| macOS (arm64, clang) | CI workflow | CI | yes (unit + differential, CI) |
| Android / Termux (Bionic) ARM64 | CI (NDK) | CI (qemu-aarch64) | yes, emulated Bionic in CI: hello, coroutines and patterns match the reference; not a device run |
| Windows x86-64 | no (runtime not audited for MSVC) | no | no |
| WebAssembly | no backend yet | no | no |

"Compiled" never implies "validated": emulated runs are labelled as such.

## Known gaps

Summarized in `docs/limitations.md` (tracked entries). The most important
for real projects: call-site names are not recovered in diagnostics or
`debug.getinfo` (L-010/L-011), dynamic code loading is unavailable in
strict mode by contract, and non-tail recursion depth is bounded by the C
stack (a clean error, not a crash).

## Modes

- strict: implemented (default).
- dynamic: implemented (Native Dynamic loader, Linux validated).
- compat, bundle: accepted by the CLI, documented, not implemented.

## Next concrete action

1. Conformance: `docs/CONFORMANCE.md` tracks every verified difference.
   All 17 Quality Lab findings pass their reproductions; the tracked
   remaining items are QA-003 stability (historically nondeterministic),
   `package.searchers` and `package.loadlib` (Interop), and the
   official-suite differences listed by the diagnostic run.
2. Benchmark campaign (G8.5): the on-demand job needs `luanc.yml` on the
   default branch (or a `[bench]` marker) before `workflow_dispatch`
   works.  Profile types, dce, parse, GC, calls, strings and coroutines
   there, never on the development host.
3. Runtime tail: call-site names in diagnostics and `debug.getinfo`
   (L-010/L-011), recursion depth (L-033), Windows validation.
4. Interop: userdata and C modules (D-015) through the SDK contract in
   `docs/EXTENSIONS.md`.
