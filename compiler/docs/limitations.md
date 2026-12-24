# Known limitations

Nothing here is silent: each entry is a deliberate, tracked gap. A
capability not listed as implemented in README/STATUS must be assumed
missing. Entries are removed only with a differential test or a CI run as
evidence.

## Toolchain and platform

- **L-001** The C backend needs a C99 compiler (gcc/clang). MSVC is not
  supported yet; the generated code no longer uses VLAs, but the runtime
  has not been audited for MSVC.
- **L-002** (resolved) All-results calls were bounded by the frame margin.
  Register windows now live on a shared value stack and expand up to
  `LNC_MAXSTACK` (1M slots), like the reference. The entry is kept for
  numbering continuity.
- **L-003** Module compilation covers static `require("literal")` plus
  project manifests (`luanc.project.lua`) that close the set of modules and
  embed static assets; dynamic `require` works only with a manifest.
  Separate compilation (one translation unit per module, content-addressed
  object cache, incremental linking) is implemented (G3.3). Modules
  written in C are not supported.
- **L-004** AOT artifacts use the C backend (gcc/clang); Native Dynamic
  has direct backends for Linux x86-64 and Linux AArch64 in addition to
  the C-toolchain fallback.  x86-64 is executed locally and in CI;
  AArch64 direct code is validated through the embedded-blob QEMU harness
  (including static Bionic ARM64), while full AArch64 fastlib/dlopen
  dynamic loading and Apple/Windows JIT loaders are not locally claimed.

## Language and runtime

- **L-005** (resolved) Coroutines are implemented (`coroutine.create/resume/
  yield/wrap/running/status/isyieldable/close`) on separate C stacks with
  per-thread execution state (D-013). The POSIX `ucontext` path is the one
  validated (Linux x86-64, including ASan/UBSan); the Windows fiber path is
  written but unvalidated. Each coroutine reserves its own value stack
  (`LNC_MAXSTACK` slots) and a 1 MiB C stack (`LUANC_COSTACK` overrides);
  virtual memory is committed lazily by the OS.
- **L-034** `coroutine.isyieldable` and the "attempt to yield across a
  C-call boundary" rule are enforced at the boundaries verified against
  the reference (main thread, `table.sort` comparator, `gsub` replacement
  function, xpcall handler). Other C library callbacks are not audited
  one by one yet.
- **L-006** (resolved) String patterns are implemented natively
  (`string.find/match/gmatch/gsub`, `luanc_pattern.c`). The entry is kept
  for numbering continuity. `string.dump` works in dynamic builds (L-026).
- **L-007** Standard library subset: `io` covers file handles (open,
  close, read, write, lines, seek, flush, input/output, type, stdin/stdout/
  stderr), `utf8` is complete, `io.popen` runs pipes (closing them waits for
  the child and reports exit/signal like the reference), and `require`
  exists for statically resolved modules (NC4). `load`/`loadfile`/`dofile`
  exist but cannot execute code in strict mode (L-026). Dynamic builds
  also search `package.path` (from `LUA_PATH` or a default) when a module
  is not compiled in. `package.searchers` is a real table that `require`
  walks (preload, the Lua path in dynamic builds, and the C searchers that
  only report candidates). The `debug` library has getinfo, traceback,
  get/setmetatable, get/setupvalue, get/setlocal, upvalueid, upvaluejoin,
  sethook and gethook (see L-011); `getuservalue` and `upvalueid` on C
  closures are absent.
- **L-008** (resolved) Weak tables (keys, values and ephemerons) and
  `__gc` finalizers (order, resurrection, weak interaction, close of the
  state, errors swallowed) are implemented.  The GC is precise
  mark-and-sweep but stop-the-world and non-incremental.
- **L-009** (resolved) `<close>` variables are now closed on normal exits,
  returns, breaks, gotos and error unwinding, with `__close` receiving the
  error object; a failing `__close` replaces the error and the remaining
  variables are closed with the new one. The entry is kept for numbering
  continuity.
- **L-010** Runtime error messages carry variable details
  (`(local 'x')`, `(global 'y')`, `(field 'z')`, `(method 'm')`,
  `(upvalue 'u')`) from a register-origin pass over the lowered code, with
  each local's live range (a reused slot keeps the name of the scope that
  is active at the instruction).  Operand naming comes from a
  register-origin pass over the lowered code; the official `errors.lua`
  passes end to end in dynamic mode, covering every `checkmessage`
  assertion, the 500-case `testrep` limit, upvalue/local limits, binary
  chunks and token messages.
  C library argument errors are formatted like `luaL_argerror`: the
  function is named from the call site (short field/method/global name)
  or, when called through a value such as `pcall(f, ...)`, by its
  qualified name from `package.loaded` (falling back to `?`), and a method
  call does not count `self`.  The common type/integer checks use this
  path; a few explicit range messages still hardcode the short library
  name.
- **L-011** Debug information is carried per function (source, line,
  upvalue names, register names); a dynamically loaded source chunk is
  the main function itself with a `_ENV` upvalue, line 0 metadata and
  the reference's vararg/parameter information.  `debug.getinfo`, `traceback`,
  `getlocal`/`setlocal`, `get/setupvalue`, `get/setmetatable`,
  `upvalueid`/`upvaluejoin`, `sethook`/`gethook`, `setuservalue`/
  `getuservalue` and `getregistry` exist; `traceback` accepts a thread and
  reports global/module names from `package.loaded`, C frames, metamethod
  names and `(...tail calls...)`.  Every C function has a frame, so C
  frames appear in levels and call/return hooks fire for them; the main
  thread carries a closure-less bottom C frame.  A Lua function reached by
  a tail call loses its call-site name like the reference, while a
  tail-called C function keeps it and is shown with a retained Lua frame
  below it (the retained frame does not expose its locals).  Metamethod
  frames (arithmetic, index, newindex, len, concat, close) are named; an
  error handler runs at the error point with the erroring frames alive and
  sees the same frame stack as the reference.  `debug.getlocal` on a C
  frame returns nil (the reference exposes raw PUC C-stack temporaries
  such as `(C temporary), 0`; those are an implementation artifact of
  PUC's stack, not ported), `setlocal` on a C frame returns
  `(C temporary)`; a static temporary slot can show `(temporary)` where
  the reference returns nil.  Hooks do not expose varargs through
  `getlocal`, the `getinfo` option `r` is not implemented, and hooks may
  yield where the reference sometimes refuses.  Constant-folded named
  locals keep their value for `getlocal` (DCE preserves active local
  stores).  The official `locals.lua` passes in non-probe dynamic mode.
  `lastlinedefined` is reported for closures loaded through the Native
  Dynamic JIT (source or translated PUC 5.4 binary chunks); closures
  emitted directly by the C AOT backend still report -1 because the
  C-backend closure layout has no field for it.
  The registry has the internal `__luanc_hash_parts` C helper used by the
  compiler signature module and `__luanc_fastcompiler` for the in-process
  compiler module; they are visible through `debug.getregistry` like any
  registry entry.
- **L-012** `#t` returns a valid border but can differ from the reference
  for tables with holes (the Lua specification allows any border).
- **L-013** (resolved) String library functions coerce numbers to strings
  like the reference; the converted value stays in the caller's argument
  window so the GC keeps it alive.
- **L-014** `math.random` uses a process-global xorshift generator whose
  sequence differs from Lua 5.4's xoshiro256**.
- **L-015** (resolved) `os.exit(code, close)` runs pending finalizers when
  `close` is true (the default is false, so nothing runs), like the
  reference.  `<close>` variables of the running chunk are not unwound by
  `os.exit`, matching the reference.
- **L-016** (resolved) An error inside an `xpcall` message handler now
  produces `error in error handling`, like the reference. The entry is
  kept for numbering continuity.
- **L-017** (resolved) `error(msg, level)` prefixes position information
  from the requested level (the caller by default), and `assert` reports
  the position too. The entry is kept for numbering continuity.
- **L-018** (resolved) `debug.setmetatable`/`getmetatable` set a metatable
  for values of any basic type (one per type, numbers share theirs), and
  the operators honour them. The entry is kept for numbering continuity.
- **L-019** `arg` has no negative indices; `arg[0]` is the executable
  path (`arg[-1]` etc. of the reference are absent).
- **L-020** No userdata and no C modules (`package.loadlib`).
- **L-021** NaN formatting depends on the platform (`-nan` here), as in C.
- **L-022** Only `return f()` becomes a tail call; that matches the
  reference, and it is trampolined so it does not grow the C stack.
- **L-023** The GC is triggered by allocation thresholds only and is a
  stop-the-world mark-and-sweep collector: `collectgarbage("step", k)`
  accumulates work units and runs one full collection when a cycle
  completes (`dosteps(10) < dosteps(2)`, `dosteps(20000) == 1` hold); a
  reentrant call from a finalizer validates its option/argument and
  returns one nil.  Mode switches remember the mode and return the
  previous name; the default is `generational` like the reference, and
  both modes run the same collector.  A stopped collector leaves explicit
  steps inert in generational mode while incremental steps still advance
  (an explicit `collect` still runs in both), matching the reference.
  Finalizers created during state close are not queued for finalization
  (like the reference's closing state).  The official `gc.lua` passes in
  dynamic mode.  There is still no incremental granularity or real
  generational mode: both modes run the same stop-the-world collector.
  `LUANC_GCSTATS=1` exposes collection counts and the maximum pause;
  on `compiler/benchmarks/gc.lua` (peak live heap ~1.05 MB) it reports
  99 collections in 12.8 ms total with a 0.21 ms maximum pause, showing
  that the pauses are a single mark/sweep over the live heap, not a
  collection increment.  A real incremental or generational collector
  would need barrier support on every store path and is intentionally
  not approximated.
- **L-024** (resolved) `tostring` honors a metatable `__name` (`type`
  still does not, like the reference). Error messages do not use
  `__name` yet. The entry is kept for numbering continuity.
- **L-025** `string.format` supports `%d %i %u %o %x %X %c %f %F %e %E %g
  %G %s %q %%`; `%a`, `%A`, `%p`, `%n` are absent.  A plain `%s` keeps the
  whole byte string (embedded zeros included); with width or precision it
  treats data as a C string and rejects embedded zeros like the reference.
  Conversions are rendered into a growable buffer, so arbitrarily long
  values work, and widths the reference rejects for not fitting its fixed
  buffer are accepted.
- **L-026** In strict AOT, `load`, `loadfile` and `dofile` cannot run
  arbitrary code at run time: `load`/`loadfile` return nil plus
  "dynamic code loading is not available in strict AOT mode" and
  `dofile` raises it (the strict contract, see docs/contracts.md).
  `load("literal")` is still resolved statically when the program never
  rebinds `load` (G4.2); not covered there: non-literal chunks, binary
  mode, `local f = load; f(...)`, a shadowed `_ENV` without explicit env,
  and `loadfile`/`dofile` resources.  `string.dump` in strict builds
  raises "unable to dump given function" because every function is native.

  Native Dynamic builds now implement the reference contracts:
  `load`/`loadfile`/`dofile` compile source chunks (including reader
  functions and explicit nil env) with the in-process x86-64 compiler and
  return native closures; syntax errors are nil plus the reference
  message; and `string.dump` emits a standard Lua 5.4 31-byte header with
  an `LNCBIN1` snapshot (strip flag, source kind, function id, source and
  original chunk name) that `load` recompiles natively.  Standard PUC Lua
  5.4 binary chunks are parsed and translated to LuaNC IR and native
  code.  Supported binary formats are exactly: (1) `LNCBIN1` written by
  dynamic `string.dump` (which wraps the source snapshot in a standard
  31-byte Lua 5.4 header) and (2) standard PUC Lua 5.4 bytecode with
  little-endian 8-byte integers/numbers (header version 0x54, format 0,
  `LUAC_DATA`, sizes 4/8/8).  PUC 5.1-5.3/5.5 and LuaJIT binary chunks
  are rejected, as are truncated, malformed, wrong-endian, wrong-version
  or over-deep (>200 nested) chunks.  A function loaded from a PUC
  binary chunk cannot be re-dumped (its source text is absent); stripped
  PUC chunks retain their source `=?`/`linedefined`/`lastlinedefined`
  metadata and `string.dump(f, true)` strips source/local/upvalue names
  while preserving line/parameter metadata.  The external C-toolchain
  fallback on non-JIT targets keeps the older per-chunk cost model.
  Official `calls.lua` passes and `errors.lua` exits 0 with every
  assertion passing in dynamic mode (the oracle adapter reports
  PASS_STDOUT_DIFF only for the known L-033 C-stack recursion count
  line), including binary-chunk and `string.dump` cases.
- **L-027** The table array part only grows through constructors and raw
  integer writes; `t[#t+1] = v` is correct but may use the hash part and
  be slower.
- **L-028** `goto`/label visibility follows the reference rules (including
  the end-of-block rule); exotic nestings are covered by tests but are an
  area to keep fuzzing.
- **L-029** Numeric `for` follows Lua 5.4 semantics exactly by design;
  Lua 5.5's changes (const loop variables) are not part of the target.
- **L-030** (resolved) Per-module object caching and incremental linking
  exist (G3.3); the whole-artifact cache is still used for single-file
  builds. The entry is kept for numbering continuity.
- **L-031** (resolved) `io.stdin/stdout/stderr`, `io.input/output` and
  `io.read/write` exist; `print` writes to C stdout like the reference.
  The entry is kept for numbering continuity.
- **L-032** No PGO, unboxing or inlining passes yet: proven-integer
  operations are specialized (wrapping arithmetic, bitwise, comparisons),
  but values are still boxed tagged values and every unproven operation is
  the generic checked runtime path (NC5 continues).
- **L-033** Lua calls are C calls in the generated code, so non-tail
  recursion depth is bounded by the C stack (approximately 4.6k levels
  with an 8 MB stack; official `errors.lua` measures 4,654 native calls
  vs 999,962 in PUC, which is its only oracle stdout-diff line in dynamic
  mode) instead of the reference's value-stack bound.  The count is an
  implementation-defined recursion limit, not a language semantic: both
  implementations raise a catchable `"stack overflow"` error, pass every
  assertion in `errors.lua`, and recover for repeated overflows; PUC's
  own printed count depends on its `LUAI_MAXSTACK` value-stack limit.  The
  remaining oracle difference is only that implementation-specific count
  line; it is not hidden and the oracle is not relaxed.  A fully iterative
  call architecture would remove the difference at the cost of a large
  runtime/trampoline redesign.

## Native Dynamic (G4.3 prototype)

- **L-035** Native Dynamic on Linux x86-64 and Linux AArch64 uses an
  in-process fast compiler module plus direct target code generation
  (`x64/asm.lua`, `x64/emit.lua`, `arm64/asm.lua`, `arm64/emit.lua`); the
  C-toolchain shared-module path remains as an explicit fallback for
  other platforms or when no fast compiler module is available.  `load`
  accepts source strings, reader functions, LuaNC `LNCBIN1` binary
  snapshots and PUC 5.4 binary chunks.  A chunk that `require`s a module
  absent from the host fails to compile.  JIT program mappings are
  reclaimed when their last closure is swept; a closure opened while its
  program is being reopened reserves its closure credit before GC can
  release the mapping.  C shared modules stay loaded for the life of the
  process.  Measured per loaded JIT chunk after priming the fast compiler:
  about 0.1-0.9 KB heap and 34 KB RSS (the dynamic test asserts bounded
  growth).  The persistent chunk cache is bounded by
  `LUANC_DYNCACHE_BUDGET` (allocated-size budget in bytes, suffix
  `k`/`m`/`g` accepted; default 16 MiB; `0` disables persistent chunk
  caching so chunks compile in memory and mappings are reclaimed with
  closures).  An oversized/legacy cache is pruned once at first use; a
  full cache admits only new entries that fit (no per-chunk eviction
  churn, keeping both peak and cumulative writes bounded; delete the
  cache directory to refresh which chunks are cached).  The same budget
  bounds the C-toolchain fallback, whose module file is unlinked after
  `dlopen` when not persisted.  The cache must be private to the user
  (refused otherwise); admission and atomic publication are lock-free, and
  removing entries by hand is safe.  A killed writer can leave `tmp-*`
  files (never usable: an entry is trusted only when its full content
  hash matches).  Compiler identity covers files named by `LUANC_BIN`,
  not what a wrapper runs transitively; `LUANC_FASTLIB` is outside the
  chunk-cache key and should be paired with a fresh cache.  The fastlib
  module cache (`$XDG_CACHE_HOME/luanc/fastlib/fast-<hash>.so`) is keyed
  by ABI, runtime signature, architecture, compiler command content and
  compiler source-tree content; `LUANC_CFLAGS` is cleared only for the
  internal fastlib build because sanitized compilation of that large
  multi-unit module exceeds CI budgets (host runtime and JIT blobs remain
  sanitized).  The AArch64 direct backend is validated by the
  embedded-blob QEMU harness (23 programs, malformed blobs, multi-state
  isolation and GC lifecycle; also static Bionic via the NDK); full
  AArch64 fastlib/dlopen dynamic loading and Apple/Windows executable
  memory restrictions (MAP_JIT/entitlements, VirtualAlloc) are not
  claimed.  The measured JIT cost is in L-038.
- **L-036** There is no PUC-Lua C API compatibility: native libraries use
  the LuaNC ABI (D-015). General userdata with metatables and `__gc` for C
  extensions is not implemented yet (`FILE*` is the only userdata).
- **L-037** An expression that needs more than the IR slot limit (250) at
  once is rejected with "function or expression needs too many registers".
  Table constructors are flushed in batches of 50 like the reference, so
  the large literal tables of TermLib's `wcwidth`/`unicode_tables` compile;
  other single expressions (a call with hundreds of arguments) can still
  exceed it. Found compiling TermLib applications.
- **L-038** On Linux x86-64 and Linux AArch64 every distinct run-time
  `load()` chunk is compiled in process by the fast compiler and emitted
  as an `LNCJIT1` (version-3) target program blob (no C compiler
  subprocess, no interpreter and no bytecode VM); unique chunks still do
  not hit the content-addressed chunk cache, but the cost is the
  frontend/optimizer/emitter instead of a C toolchain.  For small `-O1`
  chunks the lightweight tier skips the types pass and DCE (`-O2` keeps
  the full optimizer; `LUANC_FAST_TIER_MAX=0` disables the tier).  Final
  soft construct-shaped profile (4,664 compiled chunks of 5,204 loads):
  fastcompile mean 0.90 ms/chunk (parse 0.18, lower 0.15, x64 0.40,
  verify 0.06, resolve 0.05, fold 0.02), publish 0.058 ms (no-churn
  cache), jitopen 0.018 ms, cache lookup 0.022 ms; the previous profile
  was 2.37 ms/chunk (parse 0.32, lower 0.18, dce 0.29, types 0.15,
  verify 0.11, x64 1.03).  Official `constructs.lua` (206,780 loads /
  205,204 unique chunks) completed locally in 256 s with `OK`
  under the 900 s budget (previous checkpoint: 575 s; 293 s before the
  no-churn cache admission), peak RSS 103 MB (103,016 KB), peak cache
  16.2 MB (16,556 KB) / 4,082 files (2,048 `.so` entries),
  down from ~1.6 GB / 205,198 entries / 355,749 files (>99% disk
  reduction; the legacy `.so` suffix remains).  Official `gc.lua` and
  `locals.lua` PASS in the dynamic JIT oracle run (timeout 900).
  Residual cost: every unique source chunk still spends ~1 ms of
  compile-time CPU in parse/lower/verify/emit plus GC, and the 120 s
  stretch target is not reached; the C-toolchain fallback keeps the old
  40-130 ms/chunk cost on non-direct targets and the AArch64 backend has
  not yet been measured on the official constructs workload.  The long
  job remains the budget gate; no test-suite special case or hidden
  interpreter is used.
