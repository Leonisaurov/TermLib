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
- **L-004** Only the C backend exists. Linux x86-64 is the only platform
  executed locally; ARM64/QEMU and sanitizer runs belong to CI and are not
  claimed before they are observed.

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
  for numbering continuity. `string.dump` is still absent.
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
  probe matches every `checkmessage` assertion through line 280,
  including the negative assertions that require no name in a
  short-circuit expression (the probe logs those as expected `find
  failed` diagnostics).  Coverage after that point is not reached because
  of the binary-chunk boundary (L-026).
  C library argument errors are formatted like `luaL_argerror`: the
  function is named from the call site (short field/method/global name)
  or, when called through a value such as `pcall(f, ...)`, by its
  qualified name from `package.loaded` (falling back to `?`), and a method
  call does not count `self`.  The common type/integer checks use this
  path; a few explicit range messages still hardcode the short library
  name.
- **L-011** Debug information is carried per function (source, line,
  upvalue names, register names).  `debug.getinfo`, `traceback`,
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
  stores).  The registry has the internal `__luanc_hash_parts` C helper
  used by the compiler signature module; it is visible through
  `debug.getregistry` like any registry entry.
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
  (like the reference's closing state).  There is no incremental
  granularity or real generational mode.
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
- **L-026** `load`, `loadfile` and `dofile` cannot run arbitrary code at
  run time in strict mode: `load`/`loadfile` return nil plus
  "dynamic code loading is not available in strict AOT mode" and
  `dofile` raises it (the strict contract, see docs/contracts.md).
  `load("literal")` is resolved statically when the program never
  rebinds the global `load` (G4.2); not covered: non-literal chunks,
  binary mode, `local f = load; f(...)`, a shadowed `_ENV` without an
  explicit env, and `loadfile`/`dofile` resources.
  `string.dump` raises "unable to dump given function" because every
  function is native.  The official `calls.lua` and `errors.lua` load
  binary chunks (`load(string.dump(f))`): they cannot pass without a
  bytecode loader, which the strict AOT contract excludes by design - a
  documented boundary, not a bug.  The G12.6 probe of `errors.lua` reaches
  the same boundary (`unable to dump given function` at probe line 339)
  with all earlier `checkmessage` assertions matching; the probe's `find
  failed`/`assert failed` lines are the expected negative assertions
  (`assert(false)`, `assert(nil)` and the no-name checks), not failures.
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
  recursion depth is bounded by the C stack (roughly 40k levels with an
  8 MB stack) instead of the reference's value-stack bound (~200k). The
  runtime detects exhaustion and raises a catchable "stack overflow"
  error; it does not crash. A fully iterative call architecture would
  remove the gap.

## Native Dynamic (G4.3 prototype)

- **L-035** Native Dynamic loading is validated on Linux x86-64 only
  (dlopen + exported runtime symbols). `load` accepts string chunks and
  reader functions (collected into one source string); a chunk that
  `require`s a module absent from the host
  fails to compile; loaded code is never unloaded (each distinct loaded
  module costs about 40 KB of RSS, measured, plus its constants in the
  heap).  The module cache must
  be private to the user (it is refused otherwise) and has no automatic
  pruning or storage budget: it is content-addressed, so removing it by
  hand is always safe.  A killed compiler can leave `tmp-*` files (never a
  usable module: a module is only trusted when its checksum matches).
  The compiler identity covers the files named by `LUANC_BIN`, not what a
  wrapper script runs transitively.  macOS/Windows loaders are not
  validated.  Chunk modules are built with a C toolchain at run time; the
  measured cost and the practical boundary of the official suites are in
  L-038.
- **L-036** There is no PUC-Lua C API compatibility: native libraries use
  the LuaNC ABI (D-015). General userdata with metatables and `__gc` for C
  extensions is not implemented yet (`FILE*` is the only userdata).
- **L-037** An expression that needs more than the IR slot limit (250) at
  once is rejected with "function or expression needs too many registers".
  Table constructors are flushed in batches of 50 like the reference, so
  the large literal tables of TermLib's `wcwidth`/`unicode_tables` compile;
  other single expressions (a call with hundreds of arguments) can still
  exceed it. Found compiling TermLib applications.
- **L-038** Every distinct run-time `load()` chunk is a separate native C
  compilation (the design deliberately has no interpreter or bytecode
  VM); unique chunks never hit the content-addressed module cache.  After
  G12.6 the measured native-CLI + `LUANC_DYNLINK=ld` cost is about 127 ms
  per miss in the final isolated run (cc ~85 ms, ld link ~17.5 ms, compiler
  backend ~1.6 ms including the C signature helper, frontend/lowering/
  optimization ~0.8 ms, startup ~2.7 ms, shell/I/O ~18 ms; 20 samples
  100-147 ms with `-O1`), and an earlier pass on the same host with a
  higher CPU frequency measured 76 ms (74-78 ms); warm cache hit
  0.03-0.05 ms.  Schemes
  tried and retained: C signature helper for LuaNC executables (full
  runtime hash 31 ms -> 0.6 ms), no duplicate signature/header hash for
  shared modules, conditional generated includes, `LUANC_DYNLINK=ld`;
  `-O0` modules measured within noise (not adopted because it slows
  loaded code).  The official `locals.lua` completes in dynamic mode with
  the native CLI + `ld` (measured PASS at timeout 900 even at the host's
  slower CPU state; the long job uses a 900 s budget) even though its
  probe-wrapped copy is not usable for `debug.getinfo(2)` name checks
  (wrapping `pcall` in the probe prelude changes the caller frame name).
  `gc.lua` contains 17,090 loads (16,743 unique: a 5,000-chunk `load`
  loop plus syntax fragments); the syntax fragments fail fast and the
  valid chunks need one C compile each.  With the native CLI + `ld` it
  passes the long-budget run (local PASS at timeout 900: 646 s in the
  last isolated run, 651-734 s across host states; `locals.lua` passes
  well inside the same budget).  `constructs.lua`
  generates 206,780 loads (205,204 unique valid snippets): at the
  measured C toolchain floor (~40-50 ms per tiny chunk for `cc`, ~9 ms
  for `ld` plus loader/process overhead) even perfect overhead removal
  cannot fit it in a 900 s CI budget without abandoning per-chunk C
  compilation (which would require a different native code generator or
  an interpreter, both outside the current contract).  Native Dynamic
  therefore remains cost-bound on `constructs.lua` (and `gc.lua` runs
  near the 900 s budget); the long job reports the measured outcome for
  the former instead of increasing timeouts as a substitute for it.
