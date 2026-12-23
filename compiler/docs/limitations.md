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
  is active at the instruction).  Residual differences: for an arithmetic
  error the reference names the operand that is not a number, while the
  emitter can only prefer a statically known name, so when the optimizer
  folds away the read that carried the name the reported operand can
  differ only where the reference deliberately loses the name: a value
  produced by a short-circuit expression (`(aaa or aaa) + ...`) is named
  by our register-origin pass but not by the reference's TESTSET-based
  algorithm, so the official `errors.lua` still rejects one assert that
  requires the message to contain no name.
  Argument errors raised by C library functions also carry the caller's
  source location (the reference prints none for a C function) and name
  the library function rather than the caller's `'?'`.
- **L-011** Debug information is carried per function (source, line,
  upvalue names, register names), so `debug.getinfo`, `traceback`,
  `getupvalue`/`setupvalue` and `getlocal`/`setlocal` work on real frames,
  including on a *suspended thread* (a synthetic C frame represents
  `yield`, so levels number like the reference). Line, count, call, return
  and tail call hooks run from generated code: a line event fires per
  source-line change, the count hook ticks at line changes and loop
  jumps (not per instruction), C functions emit no call/return events (the
  AOT runtime has no frame for them), and a hook may yield where the
  reference would sometimes refuse. `debug.getinfo 'n'` recovers the
  call-site name for local, field, method and global calls (upvalue and
  tail calls are unnamed like the reference); hooks do not expose varargs
  through `getlocal`, and `debug.traceback` does not accept a thread.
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
- **L-023** The GC is triggered by allocation thresholds only; there is no
  `collectgarbage("step")` granularity (it performs a full collection) and
  no generational mode.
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
  function is native.  The official `calls.lua` and `errors.lua` (line 280) load binary chunks
  (`load(string.dump(f))`): they cannot pass without a bytecode loader,
  which the strict AOT contract excludes by design - a documented
  boundary, not a bug.  Every diagnostic check of `errors.lua` before that
  point is expected to match.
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
  heap). The module cache must
  be private to the user (it is refused otherwise) and has no automatic
  pruning or storage budget: it is content-addressed, so removing it by
  hand is always safe. A killed compiler can leave `tmp-*` files (never a
  usable module: a module is only trusted when its checksum matches).
  The compiler identity covers the files named by `LUANC_BIN`, not what a
  wrapper script runs transitively. macOS/Windows loaders are not
  validated.
- **L-036** There is no PUC-Lua C API compatibility: native libraries use
  the LuaNC ABI (D-015). General userdata with metatables and `__gc` for C
  extensions is not implemented yet (`FILE*` is the only userdata).
- **L-037** An expression that needs more than the IR slot limit (250) at
  once is rejected with "function or expression needs too many registers".
  Table constructors are flushed in batches of 50 like the reference, so
  the large literal tables of TermLib's `wcwidth`/`unicode_tables` compile;
  other single expressions (a call with hundreds of arguments) can still
  exceed it. Found compiling TermLib applications.
