# Handoff

Read this first if you continue the work in a new session.

## LuaNC multilevel interpreter captures

- Dedicated branch `feat/luanc-ir-multilevel-captures`, based on the verified
  ARM64 PRoot candidate `e6b38daec08d1b3701821152d9afc0d6141c5565`.
  The LNCIR1 capture descriptor now distinguishes parent-local cells from
  parent-owned upvalues, with an 8-level lexical-depth and 1 MiB program cap.
  The runtime validates nested packages before execution and forwards shared
  cell identity through grandchildren. A fixed-parameter prelude populates
  closure parameter registers and reads its argument snapshot from GC roots;
  fixed/open vararg paths keep using that snapshot too.
- Local proof used the official Lua 5.4.9 source archive (SHA-256
  `2335b6c582a52654f94612bf10d2f4672805d05329aa6568b1d8cd9e5c6fb8e6`):
  generated x64 host normal and `LUANC_GCSTRESS=1` passed. The real host load
  fixture covers escaped grandchildren, parent-upvalue forwarding, shared
  sibling cells, separate activations/states/environments, protected failure
  recovery, fixed-parameter nil padding/truncation, and depth-9 rejection
  before `SIDE` changes. Full C/JIT harness passed 7/7 normal and 7/7 global
  stress, including 23 JIT programs, 15 malformed blob mutations, and a
  malformed grandchild capture rejected before effects. Focused vararg/open
  call C gate passed normal and stress; strict AOT audit passed with no VM or
  opcode dispatch. Exact code commit `cc7893b654aa2d3fc7c2465f666b0d5791d8c59c`
  passed x86-64 PUC Lua 5.4.9 CI run `52440583470`, job `162222365981`, and
  native ARM64 Termux PRoot CI run `52440583546`, job `162222366471`.
  ARM qualification used Termux `lua54` 5.4.9, clang 21.1.8 targeting
  `aarch64-unknown-linux-android24`, and `/system/bin/linker64`; the runner was
  Linux aarch64 with the forced PRoot backend and pinned Termux Runtime source
  `0317fa618432d7350f2f2d7a4bc941144cde5643`. Both jobs passed generated-host
  normal/stress and strict AOT; ARM also passed the full C/JIT normal/stress
  gate. This is native ARM64 Linux-hosted PRoot execution, not a physical
  Android device or SELinux sandbox qualification. Next semantic milestone:
  general variable-result calls outside the existing final-return suffix,
  after checking result counts and error behavior against PUC 5.4.

## G14 continuation - stabilization, AArch64, bounded cache and performance

- Branch `feat/lua-native-compiler`; baseline checkpoint pushed: `007d5f4`
  (`feat(luanc): in-process x86-64 JIT and binary chunks for Native
  Dynamic [long] [dynprofile]`). This continuation is committed on top of
  it; implementation commit and final CI run id are recorded in the G14
  block of `STATUS.md`/`CONFORMANCE.md`.
- **Executable memory**: `lnc_jit_open_prog` reserves the closure credit
  before `lnc_newclosure` so a GC cycle cannot release the program mapping
  while a cached program is being reopened. `lnc_jit_install` validates
  version/layout/metadata/upvalue count/fixup targets (including overflow
  checks) before `mprotect(RX)`; AArch64 clears the instruction cache.
  `compile_binary_chunks` malformed inputs and `jit_harness` reject
  malformed blobs without crashing. Lua lifecycle test covers reopening
  under GC, suspended coroutines and retained closures with
  `LUANC_DYNCACHE_BUDGET=0`.
- **Storage**: the chunk cache is bounded by `LUANC_DYNCACHE_BUDGET`
  (allocated bytes, k/m/g suffix; default 16 MiB; 0 disables persistent
  chunk caching). Oversized caches are pruned once; a full cache admits only
  entries that fit (no per-chunk eviction churn, bounding peak and
  cumulative writes); the C fallback obeys the same budget and unlinks
  unpersisted temp modules after `dlopen`. Official `constructs.lua`
  peak cache 16.2 MB (16,556 KB sampled peak; 4,082 files, 2,041 `.so`
  entries; 4.0 MB of payload, 17 MiB allocated finally), down from ~1.6 GB
  / 205,198 `.so` / 355,749 files on the previous checkpoint. The fastlib cache
  remains separate under `$XDG_CACHE_HOME/luanc/fastlib`, keyed by ABI,
  runtime signature, architecture, compiler content and source tree.
- **Performance**: fastlib is built at `-O2`; the x64 emitter caches
  argument/call encodings with bounded caches, uses r12 data base and r13
  value-stack base, combines prologues per shape and replaces the opcode
  if-chain with handlers; lexer/parser/lowering/verifier were optimized;
  small `-O1` chunks skip types/DCE (`LUANC_FAST_TIER_MAX=0` disables the
  lightweight tier; `-O2` keeps the full optimizer). Official
  `constructs.lua` completes `OK` in 256 s (final local run under the
  900 s budget; 293 s before no-churn cache admission; previous checkpoint
  575 s), 206,780 loads / 205,204 unique; soft profile fastcompile mean
  0.90 ms/chunk (parse 0.18, lower 0.15, x64 0.40, verify 0.06, resolve
  0.05, fold 0.02; publish 0.058, jitopen 0.018, cache lookup 0.022 ms).
  Peak RSS of the final run: 103 MB (103,016 KB). Stretch target
  120 s is not reached (remaining cost is per-unique-chunk
  parse/lower/verify/emit CPU + GC).
- **AArch64 direct backend**: `backend/arm64/{asm,emit,fastlib,init}.lua`
  shares IR, verifier, helper ABI and `LNCJIT1` v3 layout (72-byte
  descriptor with `lastlinedefined`) with x86-64; AAPCS64, x19/x20 bases,
  W^X + `__builtin___clear_cache`, PC-relative data, long branches.
  `run_jit_backend_tests.lua` executes 23 programs + 15 malformed blobs +
  multi-state + lifecycle under QEMU AArch64 (NDK static Bionic and x64
  harness both 4/4). Platform boundary: cross-compilation + QEMU
  execution (emulated Bionic static), not physical ARM64/Android app
  launch; Apple MAP_JIT entitlements and Windows loaders are not claimed.
  Full AArch64 fastlib/dlopen dynamic loading is not locally validated
  (CI job `cross-android` runs the direct harness; `cross-aarch64` still
  covers the C backend).
- **Binary chunks**: `run_dynamic_tests.lua` now compares PUC-generated
  bytecode fixtures line-for-line against PUC stdout (constants, nested
  closures/upvalues, env replacement, varargs, tables, stripped and plain
  metadata including `lastlinedefined`, errors, binary/text modes, binary
  readers, malformed/truncated headers, self `string.dump` round-trips).
  Supported binary formats are only LuaNC `LNCBIN1` and stock PUC 5.4
  little-endian 8-byte integer/number bytecode; PUC 5.1-5.3/5.5 and LuaJIT
  are rejected; undump recursion is capped at 200. `string.dump(f,true)`
  strips debug names/lines while preserving line metadata.
- **ABI**: `DYNABI` is now `luanc-dynamic-7` for the per-state load-policy
  field in `lnc_state`; rebuild dynamic artifacts. C-AOT closures still
  report `lastlinedefined=-1`; JIT source/PUC closures report the real value.
  Runtime signature is
  `e6489cbde9343099` on the final sources (it changed again), so dynamic
  modules, fastlib caches and chunk caches built before this commit must
  be rebuilt; `LNCJIT1` blob version is 3.
- **Benchmarks**: `compiler/benchmarks/jit.lua --runs=3` totals (ms)
  PUC 1065.2, LuaJIT 763.9, C AOT 1324.1, C-dynamic fallback 1157.5,
  direct JIT 1515.2; cold unique chunk direct JIT 2.632 ms CPU vs
  121.42 ms wall for the C fallback.  Warm JIT is not faster than the C
  backend/PUC (boxed helper calls); see `CONFORMANCE.md` for the table.
- **Unit test count**: 98/98 on this branch. The 100/100 count is on the
  integration branch (`6aac559`), where `fd437e8` added two
  `compiler/tests/test_project.lua` tests (`one file under two require
  names is one module`, `one chunk name with different source is
  ambiguous`) for integration-only `compile_project` alias/ambiguity
  diagnostics. This branch never had more than 98 unit tests; no test was
  removed, renamed, skipped or weakened.
- **Remaining semantic limits**: L-033 is an implementation-defined C-stack
  recursion bound (4,654 native vs 999,962 PUC in `errors.lua`); all
  assertions/exit code pass and the oracle is not relaxed. L-023 remains
  stop-the-world mark-and-sweep (`LUANC_GCSTATS=1` on `benchmarks/gc.lua`:
  99 collections, 12.8 ms total, max pause 0.21 ms at ~1.0 MB live; no
  real incremental/generational mode). L-011 still documents C-stack
  temporary visibility, `getinfo 'r'`, hook varargs and static temp slots
  (JIT `lastlinedefined` improved). L-026 strict AOT boundary unchanged.
  QA-003/QA-035/QA-036 statuses unchanged (historical verdicts preserved).
- **Validation request**: focused revision-specific request prepared in
  `compiler/docs/Q12_VALIDATION_REQUEST.md` (independent lab; no verdict
  claimed here). Historical Q9/Q11 reports are untouched.
- **Local tests (final checkpoint)**:
  `lua5.4 compiler/tests/run_tests.lua` 98/98;
  `run_differential.lua` 40/40;
  `run_project_tests.lua` 2/2;
  `run_dynamic_tests.lua` 7/7 (also GC stress 7/7 under LUANC_GCSTRESS=200);
  `run_dynamic_cache_tests.lua` 19/19;
  `run_jit_backend_tests.lua` x64 4/4 and arm64/QEMU 4/4;
  clang ASan+UBSan JIT harness x64 4/4;
  sanitized dynamic tests 7/7 under clang ASan+UBSan (internal fastlib build unsanitized; host runtime/JIT sanitized);
  `run_dist_tests.lua` 12/12;
  strict `aot_audit.lua` passed;
  official `constructs` OK in 256 s.
- **CI**: baseline run `51641267746` at `007d5f4` failed the ASan
  dynamic step on a 300 s fastlib-build timeout and macOS was cancelled;
  fix: fastlib's internal build strips `LUANC_CFLAGS` (host runtime/JIT
  stay sanitized) and Clang UBSan's indirect-call metadata check is
  skipped only around the JIT entry call via `no_sanitize("function")`.
  G14 run `51660864209` at `a067f4f` (implementation `b9ef892`):
  **14/14 started Linux jobs success** (unit matrix 5.1-5.5/LuaJIT,
  native differential gcc/clang, ASan+UBSan + sanitized dynamic/JIT
  harness/GC stress, distribution, QEMU aarch64, Android Bionic +
  direct AArch64 JIT harness, TermLib PTY apps, diagnostics);
  `benchmarks` skipped on demand.  Diagnostics `official-long`: **3/3
  PASS** (`constructs`, `gc`, `locals` under 900 s);
  `dynprofile-synth-native` soft `fastcompile` 0.345 ms/chunk.  macOS was
  cancelled before any step by GitHub hosted-runner capacity (`The job
  was not acquired by Runner of type hosted`), not by a test failure.
  The `native` job's separate official diagnostic hit a configuration
  gap (`errors` at binary-chunk load because `LUANC_RUNTIME_DIR` was not
  set for script-command `LUANC_BIN`); fixed in the workflow.  Follow-up
  run `51665295924` at `f75dd7a`: **15/15 jobs success including macOS
  (clang)**; diagnostics `official-long` has `gc`/`locals` PASS and
  `constructs` exit 0 with all assertions passing (adapter
  `PASS_STDOUT_DIFF` only on the random `_ENV.GLOB1` printed value,
  line 348; clean PASS in `51660864209`).  That run also found a
  run-time `load` issue: `literals.lua:125` failed because a leading `#`
  in a run-time chunk was skipped as a shebang; fixed in the fastlib
  commit (`no_shebang=true` for raw chunks; `loadfile` still skips
  shebangs) and `literals.lua` PASSes locally, covered by the
  `dynamic/host.lua` hash/bang fixture.

## G13 continuation - in-process JIT for Native Dynamic (historical)

- Native Dynamic on Linux x86-64 no longer starts `cc`/`ld` per chunk.
  The host loads an in-process fast compiler module (compiled once by
  `LUANC_BIN` into `$XDG_CACHE_HOME/luanc/fastlib/fast-<key>.so`, or
  supplied with `LUANC_FASTLIB` for development; clear the chunk cache
  when changing that override).  It lowers source or PUC 5.4 bytecode to
  IR and emits `LNCJIT1` position-independent x86-64 blobs using the
  same verified IR as the C backend.  The runtime maps blobs executable,
  patches a 64-entry helper table, indexes programs/functions for O(1)
  closure release (`lnc_jitfn` hash table behind a private kind-6
  sentinel, so `lnc_state` layout is unchanged) and unmaps a program when
  its last closure is swept.  The C-toolchain ELF path remains as a
  fallback on other targets or when the fast compiler cannot be loaded.
- Cache blobs keep the `<key>.so` + `<key>.hash` naming for compatibility
  but contain `LNCJIT1` bytes; publication and full-content-hash
  verification stay atomic.  The runtime signature changed (rebuild old
  dynamic modules and fastlib caches); `DYNABI` remains
  `luanc-dynamic-6` because public `lnc_value`/`lnc_state`/`lnc_frame`
  layout and tags did not move.  The header only adds
  `lnc_register_dump`/`lnc_dump_function` declarations for dynamic
  `string.dump`.
- `load` source chunks are compiled as the main function itself with
  `_ENV` as upvalue 1 (no factory wrapper), restoring reference
  `debug.getinfo` line 0 / `debug.getupvalue` metadata.  Reader functions,
  first-piece mode checks, omitted vs explicit nil env and `loadfile`/
  `dofile` `@path` names follow the reference.  `string.dump` emits the
  standard 31-byte 5.4 header + `LNCBIN1` source snapshot (source kind 2
  for raw chunks; historical kind 1 wrapper snapshots still load);
  standard PUC 5.4 binary chunks are translated by `x64/undump.lua` to IR
  and compiled natively (little-endian 8-byte integer/number layout;
  PUC-loaded functions cannot be re-dumped because source text is absent).
- Evidence in this working tree:
  `run_tests.lua` 98/98; strict `tools/aot_audit.lua` passed; `run_project_tests.lua` 2/2; official
  `errors`, `calls`, `locals`, `gc` dynamic results: `errors` exits 0 with
  all assertions passing (oracle PASS_STDOUT_DIFF only on the known L-033
  stack-overflow count line), `calls`/`locals`/`gc` PASS in the oracle
  adapter under timeout 900; official `constructs` full wall 575 s under
  the 900 s timeout (output `OK`, 206,780 loads / 205,204 unique); soft
  construct profile fastcompile mean 2.37 ms/chunk (x64 1.03, parse 0.32,
  dce 0.29, lower 0.18, types 0.15, verify 0.11), publish 0.105 ms, warm
  lookup 0.031 ms, cache 1.6 GB / 205,198 entries.  Unit/dynamic/cache/
  differential results: unit 98/98, dynamic 5/5 (also 5/5 with `LUANC_GCSTRESS=200`), dynamic cache 17/17, differential 40/40, project 2/2, distribution 12/12, strict `aot_audit.lua` passes.
- Open/next: rerun the full matrix in CI (Lua 5.1-5.5/LuaJIT, differential
  gcc+clang, ASan/UBSan + GC stress, distribution, selfhost, QEMU/Android/
  macOS) with the `[long]`/`[dynprofile]` triggers; the QC docs
  (`CONFORMANCE.md`, `limitations.md`, `EXTENSIONS.md`, `contracts.md`,
  `decisions.md`, `ARCHITECTURE.md`) are updated in the same commit.
  L-011 residual debug/C-frame visibility and L-023 non-incremental GC
  remain documented; L-026 strict-AOT boundary remains by design.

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

## G12 continuation

- Final CI verification: run `51501693144` at `9ba5959`, **all 16 jobs
  success**: unit matrix 5.1-5.5/LuaJIT, native differential gcc and
  clang, ASan+UBSan differential (including dynamic + GC stress),
  distribution (clean prefix), cross aarch64 QEMU, Android Bionic ARM64,
  macOS clang, TermLib PTY applications and benchmarks.  Diagnostics
  artifact: `official-long` (gc PASS, locals PASS, constructs TIMEOUT at
  900 s, L-038), probe (coroutine PASS, errors stops only at the
  `string.dump` boundary line 339, math PASS_NONDET_TEXT), dynprofile
  synth-native mean 50.8 ms/miss (cc 26.6, link 13.9, backend 0.69,
  startup 0.96, warm 0.026 ms), gc profile 66.8 ms/miss over 1785 loads,
  valgrind-calls 0 errors (valgrind-coroutine reports stack-switch
  uninitialised-value diagnostics from the unregistered custom fiber
  stack; the step is diagnostic and continue-on-error).
- ABI: `DYNABI` is `luanc-dynamic-6` (D-016; the standalone branch moved
  5 -> 6; the integrated product's earlier pin was at 4 and is a separate
  state).  G11 changed `lnc_state` for the shared resume depth; G12.6
  changed `lnc_state`/`lnc_threadstate`/`lnc_frame`/`lnc_upval` and the
  tag set again (error-handler state, tail-call frame snapshot,
  `istailcall`, GC step/closing flags, `LNC_TLIGHT`, `type_meta` size).
  `luanc version` prints the ABI and `docs/EXTENSIONS.md` has the
  compatibility and artifact-invalidation contract: a host and a module
  must agree on `DYNABI` and on the runtime signature, and the dynamic
  cache key covers both plus the compiler binary's content.  Interop's
  branch must rebase onto this runtime and rebuild its modules; never keep
  a private copy.  The repository has exactly one runtime implementation
  (`compiler/src/luanc/backend/c/runtime/`); other checkouts are branches
  of it, not forks.
- G12.6 semantic changes (all in the differential corpus):
  - `xpcall` handler runs at the error point before unwinding, with the
    erroring frames alive; an error in the handler recurses to the limit
    and ends in `error in error handling`; the handler is non-yieldable
    and stays active through `__close` unwinding (`pcall` clears it for
    its protected call).  `xpcall` validates the handler as a function
    before running the body (no `__call` tables).
  - Every C function has a frame; `debug.getinfo`, `debug.traceback`
    (thread/message/level, global/module names, C frames, metamethod
    names, tail-call markers, bottom `[C]: in ?`), hooks and close-frame
    names (`close`/`metamethod`) follow the reference.  Tail calls to C
    keep the call-site name and retain the popped Lua frame below it;
    tail calls to Lua drop the name.  `debug.getregistry` and
    `debug.setuservalue`/`getuservalue` are implemented (the latter only
    for file-handle userdata/light userdata semantics; file handles carry
    no user values).
  - `__close`: non-closable declarations report the variable name;
    removed/uncallable metamethods raise `metamethod 'close'`;
    `coroutine.wrap` closes pending `<close>` variables on error even
    though direct `coroutine.resume` leaves them for `coroutine.close`;
    `coroutine.close` clears a message handler left active by a suspended
    `xpcall` before unwinding, so `__close` errors are raw (official
    `coroutine.lua:496-512`).
  - GC: `collectgarbage("step", k)` accumulates work and completes a full
    sweep (`dosteps(10) < dosteps(2)`, `dosteps(20000) == 1`); a reentrant
    call from a finalizer validates its option/argument and returns one
    nil; the default mode is `generational`, and a stopped collector
    leaves explicit steps inert in generational mode while incremental
    steps advance (an explicit `collect` runs in both); objects created
    during state close are not queued as finalizers; weak tables are
    cleared again after finalizer resurrection (weak `__gc` cleared before
    lookup).  Official `gc.lua` passes in the 900 s long-budget
    configuration.
  - C library argument errors use the `luaL_argerror` naming rule
    (call-site short name for direct field/method/global calls, qualified
    `package.loaded` name through `pcall`/stored values, `?` when unnamed,
    method `self` excluded); the common type/integer checks go through it
    and a few explicit range messages keep their hardcoded short name.
  - DCE preserves stores into active named locals so constant-folded
    locals keep their `debug.getlocal` value; `load` reader errors report
    the caller line.
  - `debug.getlocal`/`setlocal` on C frames remain `nil`/`(C temporary)`
    (PUC's raw C-stack temporaries are deliberately not emulated); extra
    static temporary slots can show `(temporary)`; see L-011.
- Reproduce/verify locally:
  - `lua5.4 compiler/tests/run_tests.lua` -> 98 passed.
  - `lua5.4 compiler/tests/run_differential.lua` -> 40 passed, including
    `40_error_handler.lua`.
  - `lua5.4 compiler/tests/run_dynamic_tests.lua` -> 5 passed;
    `lua5.4 compiler/tests/run_dynamic_cache_tests.lua` -> 17 passed
    (added the reverse runtime-mismatch direction and ABI check).
  - `lua5.4 compiler/tests/run_luamake_contract_tests.lua` -> 14 passed:
    the cancellation target now busy-waits in Lua instead of
    `os.execute("sleep 30")` (glibc `system()` ignores SIGINT in the
    caller while its child runs, so the old target printed "finished" and
    exited 0 instead of being ended by the group signal).
  - Local sanitizers: ASan+UBSan targeted `40_error_handler`, `15_close`,
    `20_coroutines`, `37_coroutine_errors`, `38_debug_hooks`, `09_gc`,
    `19_weak`, `21_finalizers` clean; `40_error_handler` and `09_gc` with
    `LUANC_GCSTRESS=1` clean.
  - Official `locals.lua`: PASS in non-probe dynamic mode with native
    CLI + `LUANC_DYNLINK=ld` at timeout 900 (measured 108-136 s depending
    on host load).  `--probe` on `locals` is not a valid conformance
    verdict: the probe prelude wraps `pcall`, which changes
    `debug.getinfo(2).name` seen by `__close` asserts.
  - Official `errors.lua` probe: only reaches the documented binary-chunk
    boundary (`unable to dump given function`, probe line 339); no
    checkmessage mismatches remain (the two `PROBE assert failed` and
    three `PROBE find failed` entries are expected negative assertions).
  - Official `coroutine.lua`: PASS in level-1 dynamic mode with native
    CLI + `ld` (timeout 120; the suspended-`xpcall` handler is cleared
    for `coroutine.close` unwinding).
  - Official `gc.lua`: PASS in the local long-budget dynamic run with
    native CLI + `ld` (`--timeout=900`, 646 s wall in the last isolated
    run, 651-734 s across host-load states, for 17,090 loads / 16,743
    unique; full stdout matched).  Short-form check (5,000-load
    loop skipped) also matches reference stdout.  `constructs.lua` has
    206,780 loads (205,204 unique valid snippets): the per-chunk external
    C compile makes it impossible within 900 s without abandoning the C
    toolchain architecture (L-038).
  - Native Dynamic cost (final code, native CLI, `LUANC_DYNLINK=ld`,
    `DYNPROFILE_N=20`, fresh cache): mean 127 ms/miss in the final
    isolated run (100-147 ms over 20), warm cache 0.04 ms; C compile
    ~85 ms (59-97), ld link ~17.5 ms (11-20), compiler backend ~1.6 ms
    (C signature helper 0.6 ms for the full runtime), frontend/lower/
    optimize ~0.8 ms, startup ~2.7 ms, shell/process/I/O ~18 ms.  An
    earlier pass on the same host with a higher CPU frequency measured
    76 ms/miss (74-78 ms; cc ~51, ld ~10).  `LUANC_OPTIMIZE=0` was within
    noise and not adopted.  The
    earlier ~172-283 ms/miss was dominated by duplicate full-runtime
    signature hashing (Lua loop); fixes: combined word-grouped portable
    hash + identical C helper in LuaNC executables (`__luanc_hash_parts`,
    reachable through `debug.getregistry`), no duplicate runtime/header
    signature for shared modules, only necessary generated includes, and
    the existing `LUANC_DYNLINK=ld`.  No interpreter/VM fallback is used.
- Cache invalidation identity stays content-based: chunk bytes/name, ABI,
  full runtime signature, compiler file content, `CC`, flags
  (`LUANC_CFLAGS`, `LUANC_OPTIMIZE`, `LUANC_DYNLINK`), OS/architecture;
  publication remains atomic and checksum-verified.  `L-038` records the
  constructs cost boundary, the passing `gc` long run and measured
  timings.
- Multithread stability: the runtime had four process-wide mutable
  statics.  The PRNG state and the warn flag now live in each state's
  registry (like the reference's `global_State`), and the coroutine boot
  pointer and the live C-stack counter are thread local, so two OS threads
  with their own states share nothing.  `warn` is off until `warn("@on")`,
  like the reference.
- Update procedure for the main agent and the installed SDK:
  1. pin a commit of this branch (never a branch name);
  2. build the distribution with `compiler/tools/dist.lua` and install it
     into the prefix (the tarball carries `abi <DYNABI>` in its manifest);
  3. check `luanc version` prints the expected ABI;
  4. run `compiler/tests/run_dynamic_cache_tests.lua` against it;
  5. rebase Interop onto the same commit: runtime sources come from the
     pin, and its campaigns are re-run after the rebase.
- Compile-time A/B: `compiler/tools/bench_compile.py` measures cold, warm,
  incremental and no-cache with wall time, child peak RSS and artifact
  size; the benchmarks job runs it on the corpus for G8, G10 and G12.

## G11 continuation

- Last fully green checkpoint (every job, macOS included): run 51424255080
  at `978df44`.  Earlier macOS jobs were often cancelled by the runner
  infrastructure, not by the code.
- Official suite (verified run 51347199140 at `23f949c`): 12 pass plus 2
  skipped because the reference fails them.  Passing: bitwise, bwcoercion,
  closure, coroutine, events, goto, literals, nextvar, pm, strings, utf8,
  vararg (math and sort pass with a nondeterministic-text difference).
  Still failing: `errors` (`:30`: one variable-detail case, L-010), and
  the TIMEOUTs: `calls` (binary chunks: the AOT boundary, no bytecode
  loader), `constructs`/`gc`/`locals` (cost of native compilation per
  `load()`).  `closure` and `coroutine` passed after the G11 fixes
  (weak-table scrub; xpcall arguments; tail-call result capacity; C
  function hooks; currentline of outer levels; the shared resume limit).
- `compiler/tests/probe/yield_across_c.lua` isolates nested yields through
  pcall/xpcall; the diagnostics job runs it with `[corodetail]`.
- Native Dynamic cost, measured with `LUANC_DYNPROFILE` (runs
  51271049050 and 51283049918): 120-172 ms per `load()` miss (the spread is
  runner load). `cc` plus link are ~60-66 ms of wall time, compiler
  startup 3-4 ms of CPU, frontend + lowering + optimization below 0.6 ms;
  the rest is process, shell and I/O waits. Options measured and not
  adopted: the native frontend (A/B 176.5 vs 164.1 ms per load: the
  natively compiled compiler spends more CPU in emission than the
  interpreter), `-O0` modules (155.5 ms, -5%, but the loaded code runs
  slower) and one cc invocation for compile+link (66 vs 61 ms: reverted).
  `compiler/tools/dynprofile.lua` aggregates a log; the diagnostics job
  runs the synthetic and official profiles with `[dynprofile]`.
- The `.so` cache is keyed by chunk content, so unique chunks never reuse
  it; at that checkpoint gc/locals/constructs stayed cost-bound (constructs
  alone generates thousands of distinct chunks).  G12.6 later passes
  `locals` and `gc` within the long budget while `constructs` remains
  cost-bound L-038.  The `-Bsymbolic` link, per-load
  environments, closure independence, ABI/runtime checks and atomic
  publishing are invariants.

## Compile cost (independent A/B, Quality Lab Q7)

The lab measured G10 compiling the 25-file corpus 16-17% slower than G8
(strict, O0-O2) with 7% more peak RSS and 17-24% larger binaries. Local
attribution (same corpus, `--emit=c`, no C compiler):

- IR instructions: 13709 -> 13836 (+0.9%): the frontend stages did not
  regress.
- Generated C: 1332 KB -> 1955 KB (+47%), almost all debug
  instrumentation: hooks 192 KB, `S->varinfo` 166 KB, local names 82 KB,
  call names 63 KB, upvalue names 39 KB, source positions +54 KB.
- Runtime C sources: +13%, and every `luanc compile` rebuilt them: the
  CLI compile path did not use the object cache (only `run` did), and the
  runtime is ~80% of the C handed to `cc`. `compile` now enables the
  object cache (`--no-cache` disables it, the load() path keeps it off),
  and a single-unit program also goes through `build_units` when the cache
  is on (it used one combined cc invocation and bypassed the cache):
  `test_cache` checks the routing with a stubbed `os.execute` (6 cc calls
  cold, 1 warm), and the benchmarks job times cold/warm/no-cache CLI
  compiles: on `01_values` (run 51317490630) cold 1679 ms, warm 152 ms,
  `--no-cache` 1564 ms - the warm compile only starts the CLI and links.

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
- Probe: the remaining official `errors` failure is located with `[probe]`; its detail lists the failing `checkmessage`.
