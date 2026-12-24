# Conformance with Lua 5.4

Reference: **PUC Lua 5.4.9** is the semantic oracle. Independent criteria:
the Quality Lab (`quality/reports/FINDINGS.md`, QA-001..QA-017), the
official 5.4.9 suite adapter (`quality/oracle/run_official.lua`), the
differential corpus (`compiler/tests/differential/*.lua`) and the Quality
Lab corpus (`quality/corpus/valid/*.lua`).

Status vocabulary:

- **CORREGIDO**: a fix exists and the regression passes.
- **PARCIAL**: some of the finding remains, as a documented difference.
- **PENDIENTE**: reproduces, no fix yet.
- **NO REPRODUCIBLE**: the case does not fail on the current revision.

Compatibility is **not** declared complete while any verified difference
remains.  The exact commits of a campaign are always recorded in its
report (`quality/`), never assumed from a branch name.

## G9 block (verified run 50996388576, 14 jobs success + 1 skipped)

| Front | Result |
| --- | --- |
| QA-029 `utf8.char` stack smash | CORREGIDO: one pass validates and sizes (4 bytes per argument), regression `16_io_utf8` |
| QA-025 `load` environment | CORREGIDO: free names of an inlined chunk become `_ENV.name` with chunk-local scopes; the function declares its own `_ENV` |
| QA-028 `ipairs`/`__index` | CORREGIDO (84fa711) with a differential regression |
| QA-003 `wrap` error object | OPEN, intermittent: 200-round stress regression added; not declared fixed without a zero rate |
| QA-023 `closure.lua` | OPEN: exceeds 300 s natively (probe run 50972189513); a performance lead for G9.7 |
| QA-026 Studio PTY start text | harness timing; the PTY job is green in 50996388576 |
| `debug` library | getinfo (function/level, `u`/`t`/`n`/`l`/`S`), traceback (thread/message/level, global/module names, C frames, tail markers), get/setmetatable (per type, numbers share), get/setupvalue, get/setlocal, getregistry, upvalueid/upvaluejoin (light userdata), setuservalue/getuservalue (file-handle userdata has no user values), sethook/gethook; C-stack temporaries are documented unavailable |
| `package.searchers` | configurable table walked by `require` (preload, Lua path in dynamic builds, C searchers report candidates); `package.loadlib` stays with Interop |
| `goto`/labels | repeated labels across scopes, level drop when leaving a block, label before `until` |
| `<const>`/`<close>` upvalues | assignment rejected through the upvalue chain |
| Lexer messages | token text (`near '...'`) for every official literals.lua case |
| Arithmetic messages | `attempt to divide by zero`; `number has no integer representation` |
| Chunk names in diagnostics | rendered like `luaO_chunkid` |
| `xpcall` handler errors | `error in error handling` |
| GC robustness | use-after-frees fixed in `debug.getinfo` under maximum stress; SETLIST/ephemeron fixes from G8 |
| `types` pass | successors precomputed once, O(1) worklist, no per-instruction closure |
| Separate compilation | name arrays have external linkage per unit |
| `pairs`/`ipairs` arity | missing argument raises `value expected` |

Still open: QA-003 (intermittent), `closure.lua` time, the official-suite
files whose remaining failures are documented format differences of
run-time chunk error messages (`:line:col: stage:` vs the reference's
`:line:`), hooks and debug-on-suspended-thread.

## G10 block (verified run 51235301197, HEAD 3e482c5, all jobs success)

| Front | Result |
| --- | --- |
| QA-031 `buf_add` null destination | CORREGIDO: a zero-length add returns before `memcpy`; empty captures covered by `29_qa_findings` |
| QA-032 `ipairs` counter | CORREGIDO: the increment uses unsigned arithmetic like `luaL_intop`; regression at `math.maxinteger` |
| QA-033 table use-after-free | ATRIBUIDO to the `debug.getinfo` UAF fixed in 57b5bb5 (the reported trace matches); the Quality Lab must revalidate at this pin |
| QA-003 `wrap` error object | PARCIAL: the deterministic reproducer (a call with no result slots) is fixed and valgrind found two corruptions, both fixed: the tail buffer overflowed along a `__call` chain and `pcall` popped an uninitialised frame when no Lua frame was below. Valgrind on the coroutine corpora reports 0 errors. Not declared fixed (intermittent) |
| QA-023 `closure.lua` | one real bug found: `kv` tables were treated as ephemerons, so a value with a live integer key was never cleared (the infinite weak loop). Fixed, `19_weak` covers the three weak modes - but `closure.lua` still exceeds 120 s, so it is not resolved |
| Debug hooks | `sethook`/`gethook` with `c`/`r`/`l` masks and count, per thread; events emitted from AOT code. Differences: C functions emit no call/return events and the count hook ticks at line changes and jumps, not per instruction |
| Thread debug | `getinfo`/`getlocal`/`setlocal` accept a thread; synthetic C frames for `yield` and `resume` make levels number like the reference |
| Call-site names | `getinfo 'n'` recovers local, field, method and global names from the lowering; upvalue and tail calls stay unnamed like the reference |
| Variable details (L-010) | type errors carry `(local 'x')`, `(field 'x')`, ... from a register-origin pass |
| GC roots | the running closure of a frame is marked; fresh keys/values are rooted across insertions (`debug.getinfo`, `rawset`) |
| Official suite (3e482c5) | **7 pass** (`bitwise`, `bwcoercion`, `events`, `goto`, `pm`, `utf8`, `vararg`) plus `tpack` in its own run; 2 skip because the reference fails them (`attrib`, `files`); 12 fail: `calls`, `closure`, `gc`, `locals` TIMEOUT; `constructs`, `coroutine`, `errors`, `literals`, `math`, `nextvar`, `sort`, `strings` |
| Dynamic-load cost | `gc` and `locals` timeouts are dominated by thousands of `load()` calls, each a subprocess compile in dynamic mode (documented limit, not a hang) |

The diagnostics job (`run_official.lua --probe` with per-file isolation,
the adaptive line ladder and bounded valgrind runs) is the tool for the
remaining official files; its outputs are uploaded as an artifact.

## G11 block (in progress; official matrix verified at c4d6dbb)

| Front | Result |
| --- | --- |
| QA-031/032 | still CORREGIDO in the source; the lab's executed confirmation of QA-031 stays partial (Q7) |
| QA-035/036 | NOT CLOSED: no crash in the G10/G11 campaigns, but the lab keeps them open for one clean campaign (they are intermittent) |
| QA-003, QA-023, QA-026 | still open (Q7): QA-023's `closure.lua` now passes the official run after the weak-table scrub; the QA stays open until the lab revalidates |
| Official suite (23f949c) | **12 pass** (`bitwise`, `bwcoercion`, `closure`, `coroutine`, `events`, `goto`, `literals`, `nextvar`, `pm`, `strings`, `utf8`, `vararg`; `math` and `sort` pass with a nondeterministic-text difference); 2 skip (the reference fails `attrib`, `files`); `errors` fails at `:30` (one variable-detail case left, L-010); `calls` (AOT boundary: bytecode loading), `constructs`, `gc`, `locals` TIMEOUT (cost of native compilation per load) |
| load() messages | the dynamic loader compiles the chunk as written and reports errors against the original source in the reference format (`chunkid:line: message near token`); the compiler keeps its detailed format for the CLI |
| Error details | names follow the active local at the instruction (live ranges), method lookups report  method 'x', and a C function reports its own line, not a stale one from the function that returned |
| C frames | pcall/xpcall expose their C frame to __close handlers even when called in tail position |
| xpcall | the message handler is not passed as an argument to the protected function (it was, so `xpcall(pcall, h, f)` never ran `f`) |
| Tail calls | an unbounded result window staged in the tail buffer is bounded by the buffer, not by the nearest frame (after a yield, pcall returned only its status) |
| Hooks in C | C functions emit call/return hook events; a frame exposes the line of the call it is executing (`getinfo(2, 'l')` from a callee) |
| Nested resumes | a shared depth limit fails an infinite recursion of coroutines with "C stack overflow" at 200, like the reference's `nCcalls` (it used to create 524k threads until `mmap` failed) |
| math.random | xoshiro256** with the reference's seeding: a seeded sequence is bit-identical |
| Compile cost | the +16-17% of the lab's A/B against G8 is debug instrumentation (IR +0.9%, generated C +47%, runtime sources +13%) and the runtime being rebuilt on every `luanc compile`; the CLI now reuses runtime objects through the object cache (measured on `01_values`: cold 1679 ms, warm 152 ms, `--no-cache` 1564 ms) |

## G12 block (in progress; run 51424255080 at 978df44 is fully green)

| Front | Result |
| --- | --- |
| Official suite (978df44) | **14 pass**, 2 skip, 5 failed: `bitwise`, `bwcoercion`, `closure`, `coroutine`, `events`, `goto`, `literals`, `nextvar`, `pm`, `strings`, `utf8`, `vararg` plus `math` and `sort` as PASS_NONDET_TEXT; 2 skip because the reference fails them; `errors` still fails (details at `:89` fixed, more checks pending); `calls` is the binary-chunk boundary (L-026) and `constructs`/`gc`/`locals` exceed 120 s (cost of one native compile per `load`) |
| Nondeterministic text | `math` and `sort` are classified by running the reference twice: a differing line counts as nondeterministic only when the reference itself does not reproduce it. No hardcoded patterns. |
| ABI | `DYNABI` 5 documented in `EXTENSIONS.md` with the compatibility rules and the cache invalidation policy; `luanc version` prints it |
| Multithread | the runtime had four process-wide statics; the PRNG state and warn flag are per state now, the coroutine boot pointer and C-stack counter are thread local |
| Dynamic cost | `LUANC_DYNLINK=ld` (opt-in) links a module without the cc driver: measured locally 42.6 -> 12.4 ms per link; cc stays the default |
| Compile cost | `compiler/tools/bench_compile.py` measures cold/warm/incremental/no-cache with wall time, peak RSS and artifact size; the benchmarks job runs the corpus A/B on G8, G10 and G12 |

## G12.6 closure (checkpoint `02223a0` + this working tree)

| Front | Result |
| --- | --- |
| Error propagation | `xpcall` handler runs at the error point with the erroring frames alive, receives the error object, may itself fail (recursion bounded at 200 -> `error in error handling`), is non-yieldable, and remains active through `__close` unwinding so a failing close is processed before it replaces the error. `pcall` clears the handler for its protected call (an inner pcall is not handled by an outer xpcall). `xpcall` validates its handler before running (`function expected, got ...`) and rejects callable tables like the reference. |
| Frames and traceback | Every C function has a real frame: levels, `getinfo`, call/return hooks and argument-error caller lines follow the reference. Tail calls to Lua drop the call-site name; tail calls to C keep it and keep the popped Lua frame visible below (unnamed locals there are not exposed). `debug.traceback` supports `[thread,] message [, level]`, message conversion/return rules, level<0, global/module names from `package.loaded`, `metamethod 'name'`, `main chunk`, `function <src:line>`, `(...tail calls...)` and the bottom `[C]: in ?`. `debug.getregistry` added. |
| `<close>` / wrap | Normal close frames are named `close`/`metamethod`; removed/uncallable `__close` raises `attempt to call a ... value (metamethod 'close')`; non-closable declarations name the variable; `coroutine.wrap` closes pending `<close>` variables on error (its close error can replace the original); `coroutine.close` clears a message handler left active by a suspended `xpcall`, so closing errors are reported raw like the reference. `debug.getinfo(2).name == 'pcall'/'xpcall'` inside unwinding close handlers and handler stack levels match the reference. |
| GC conformance | `collectgarbage("step", k)` accumulates work units and runs one full sweep when a cycle completes (`dosteps(10) < dosteps(2)`, `dosteps(20000) == 1`); reentrant calls from finalizers validate option/argument and return one nil; the default mode is `generational` like the reference, and a stopped collector leaves explicit steps inert in generational mode while incremental steps advance (an explicit `collect` runs in both). Objects created during state close are not queued as finalizers; weak tables are cleared again after finalizer resurrection (a weak `__gc` is cleared before lookup). Existing `09_gc`/`19_weak`/`21_finalizers` pass and the full official `gc.lua` passes in the long-budget run. |
| Library argument errors | Base/string/table/math/utf8 type and integer checks format like `luaL_argerror`: call-site short name for direct field/method/global calls, qualified `package.loaded` name when called through a value (`pcall(f, ...)`), `?` when unnamed, and method `self` excluded from the argument number. A few explicit range errors still hardcode the short library name. |
| Debug locals / optimizer | DCE preserves stores into active named locals (the constant-local `debug.getlocal` value now matches the reference); C-stack temporaries (`debug.getlocal(0,1)` etc.) and static temporary slots remain documented differences (L-011). |
| Tests | `run_tests.lua` 98/98; differential corpus 40/40 (including `40_error_handler` with handler/traceback/error-level/close/tail-call/ABI/server regressions, and `09_gc` stopped/mode/reentrant step checks); `run_project_tests.lua` 2/2; `run_luamake_contract_tests.lua` 14/14; `run_dynamic_tests.lua` 5/5; `run_dynamic_cache_tests.lua` 17/17 including both runtime-mismatch directions and ABI mismatch. |
| Official `locals.lua` | PASS in dynamic mode with native CLI + `LUANC_DYNLINK=ld` at timeout 900 (non-probe; the probe prelude wraps `pcall`, which changes the caller frame name seen by `debug.getinfo(2)` in the close tests, so probe mode is diagnostic only). Local runs measure ~108-136 s depending on host load. |
| Official `errors.lua` | Probe reaches the documented binary-chunk boundary (`unable to dump given function`, probe line 339); no remaining checkmessage mismatches before it (the two `PROBE assert failed` and three `PROBE find failed` entries are expected negative assertions/assert-false chunks, not failures). |
| Official `coroutine.lua` | PASS in level-1 dynamic mode (timeout 120): the suspended-`xpcall` handler is not applied by `coroutine.close` to `__close` errors (`coroutine.lua:496-512`). |
| Official `gc.lua` | PASS in the local long-budget dynamic run (native CLI + `LUANC_DYNLINK=ld`, `--timeout=900`, 646 s wall in the last isolated run, 651-734 s across other host-load states, fresh cache; 17,090 loads / 16,743 unique, full stdout matches the reference with the GC fixes above). CI run `51660864209` `official-long` also PASSes `gc`, `locals` and `constructs` 3/3 under 900 s. |
| Official `constructs.lua` | Cost boundary (L-038): 206,780 `load` calls / 205,204 unique valid snippets; the external C compiler alone (~40-50 ms for a tiny chunk) puts it far beyond 900 s; no semantic failure observed before the cost bound. |
| ABI | `DYNABI` moved to `luanc-dynamic-6` (D-016) for the public `lnc_state`/`lnc_threadstate`/`lnc_frame`/`lnc_upval`/tag changes. Both mismatch directions are tested (`runtime mismatch` and `reverse runtime mismatch`), ABI mismatch is checked before loading, and the dynamic cache key hashes ABI, full runtime signature, compiler content and flags. Integrated product's earlier DYNABI 4 pin is separate from this branch's 5 -> 6 move. |
| Dynamic compile cost | Final native CLI + `LUANC_DYNLINK=ld`, 20 unique + 20 cached chunks: mean ~127 ms per miss in the final isolated run (min 100, max 147; the host CPU was slower than in an earlier pass that measured ~76 ms, min 74, max 78), warm hit ~0.04 ms; final breakdown: C compile ~85 ms (min 59, max 97; conditional generated includes removed unused math.h/string.h/stdio.h), ld link ~17.5 ms (min 11, max 20), compiler backend ~1.6 ms (signature C helper ~0.6 ms for full runtime + headers), frontend/lower/optimize ~0.8 ms, startup ~2.7 ms, process/shell/I/O ~18 ms. Previously ~172-283 ms/miss (duplicate signature hashing dominated). `LUANC_OPTIMIZE=0` was within noise and not adopted; no interpreter/VM is used. |
| Sanitizers | Local ASan+UBSan (current working tree): `40_error_handler`, `15_close`, `20_coroutines`, `37_coroutine_errors`, `38_debug_hooks`, `09_gc`, `19_weak`, `21_finalizers` pass; `40_error_handler` and `09_gc` with `LUANC_GCSTRESS=1` pass. CI runs the complete sanitized and GC-stressed corpus. |
| Final CI run | Run `51501693144` at `9ba5959`: all 16 jobs success (units 5.1-5.5/LuaJIT, gcc+clang differential, ASan+UBSan, distribution, QEMU aarch64, Android Bionic ARM64, macOS, TermLib PTY, benchmarks). Diagnostics: `official-long` gc PASS / locals PASS / constructs TIMEOUT (900 s, L-038); probe coroutine PASS, errors only at line 339 `string.dump`, math PASS_NONDET_TEXT; `dynprofile-synth-native` 50.8 ms/miss (cc 26.6, link 13.9, backend 0.69, warm 0.026), gc profile 66.8 ms/miss over 1785 loads; valgrind-calls 0 errors (coroutine log has custom-stack-switch uninitialised-value diagnostics). |

## G13/G14 Native Dynamic in-process JIT (branch `feat/lua-native-compiler`, CI run 51660864209)

| Front | Result |
| --- | --- |
| Dynamic compiler | Linux x86-64 `load`/`loadfile`/`dofile` compile source chunks and PUC 5.4 binary chunks through an in-process fast compiler module (`x64/fastlib.lua`, built once via `LUANC_BIN` and cached under `$XDG_CACHE_HOME/luanc/fastlib`) and a direct x86-64 backend (`x64/emit.lua`, `x64/asm.lua`, `x64/undump.lua`). No interpreter or bytecode VM executes chunks; no C compiler is started per chunk. The C-toolchain module fallback remains for non-x86-64 or unavailable fastlib. |
| Chunk representation | Cache entries are `LNCJIT1` blobs (code, data, fixups, function metadata) mapped executable by the runtime with a 64-entry helper table, and unmapped when the last closure of a program is swept. `string.dump` emits the standard 31-byte Lua 5.4 header plus `LNCBIN1` (source snapshot, strip flag, function id, source kind, original chunk name); `load` recompiles it. PUC Lua 5.4 binary chunks are translated to IR and compiled natively; PUC-loaded functions have no source snapshot to re-dump. |
| Load semantics | Raw source is compiled as the main function itself with `_ENV` as its first upvalue (no factory wrapper): `debug.getinfo(f,"S"/"u")` reports line 0, one `_ENV` upvalue and vararg metadata like the reference. Reader functions, mode checks on the first non-empty piece, omitted vs explicit nil env, `loadfile`/`dofile` `@path` names and reference-formatted syntax errors are covered. A leading `#` is not a shebang for `load` (run-time fastlib parses raw chunks with `no_shebang=true`; only `loadfile`/`dofile` blank a leading `#` line). `load`/`loadfile`/`dofile`/`string.dump` and binary chunks now make official `errors.lua` and `calls.lua` complete successfully (`calls.lua` is PASS; `errors.lua` exits 0 with every assertion passing but the oracle adapter records PASS_STDOUT_DIFF for the known L-033 stack-overflow call-count line: 4654 native vs 999962 PUC). |
| Dynamic cache and ABI | `DYNABI` stays `luanc-dynamic-6`: public `lnc_value`/`lnc_state`/`lnc_frame` layouts and tags did not change; only additive declarations (`lnc_register_dump`, `lnc_dump_function`) appear in the header, while the runtime signature changed so old dynamic modules and fastlibs are refused and must be rebuilt. Chunk cache keys still hash chunk bytes, raw name, ABI, runtime signature, compiler command content, C compiler, flags, OS and architecture; entries are published atomically and trusted only when the full content hash matches. `run_dynamic_cache_tests.lua`: 17/17 pass (cold fastlib build, warm reuse, compiler-content invalidation, corrupt/missing-checksum in-process rebuild, interrupted/concurrent consistency, private/spaced paths, runtime/ABI mismatch rejection). |
| Performance | Soft constructs profile (5198 misses, 5204 loads; see `limitations.md` L-038): fastcompile mean 2.37 ms/chunk (parse 0.32, lower 0.18, dce 0.29, types 0.15, verify 0.11, x64 1.03), publish 0.105 ms, warm cache 0.031 ms. Official `constructs.lua` (206,780 loads / 205,204 unique chunks) completed locally in 575 s with OK under the 900 s budget. |
| Official matrix (dynamic, in-process JIT) | `errors` PASS_STDOUT_DIFF (only L-033 stack-overflow call count; exit 0, all assertions pass); `calls` PASS; `locals` PASS; `gc` PASS (oracle adapter, dynamic, timeout 900); `constructs` completed `OK` in the direct local run (256 s) and CI run `51660864209` passed `constructs`, `gc` and `locals` 3/3 under 900 s. |
| Tests | `run_tests.lua` 98/98; `run_dynamic_tests.lua` 5/5 (also 5/5 under `LUANC_GCSTRESS=200`, with the compiler build un-stressed); `run_dynamic_cache_tests.lua` 17/17; `run_differential.lua` 40/40; `run_project_tests.lua` 2/2; `run_dist_tests.lua` 12/12; strict `aot_audit.lua` passed (no Lua library, VM symbols, opcode dispatch or source in strict artifact). |
| Residual limits | L-011 (C-stack temporary visibility, `getinfo 'r'`, hook varargs, static `(temporary)` slots) and L-023 (stop-the-world collector with reference `collectgarbage` surface, no real incremental/generational mode) remain documented; L-026 strict AOT still has no runtime loader by design; per-chunk JIT compilation is still O(ms) CPU for unique chunks and non-x86-64 keeps the C-toolchain fallback. |


## G14 stabilization, portability and resource review (branch `feat/lua-native-compiler`)

| Front | Result |
| --- | --- |
| Native backend | The direct x86-64 emitter is hardened and speeded up without changing the IR/helper contract: cached instruction/call encodings, r12 data base + r13 register window, direct branch/control encodings, cached per-shape prologues, bounded module-level encoding caches and a small-function `-O1` lightweight tier (types/DCE skipped when the cost exceeds the benefit; `-O2` keeps the full optimizer; `LUANC_FAST_TIER_MAX=0` disables it). The lexer/parser/lowerer/verifier were optimized (byte-class tables, table-driven binops, per-op verifier field lists) with the unit/differential suites unchanged. |
| Executable memory and lifetime | Programs reserve a closure credit before allocating a closure (`lnc_jit_open_prog`), closing a GC race where reopening a cached program could let the GC release its executable mapping during `lnc_newclosure`. Blob installation validates version, layout, metadata bounds, entry upvalue count and every fixup target before `mprotect(RX)`; AArch64 additionally synchronizes the instruction cache. The embedded-blob harness verifies 15 malformed mutations, two isolated states with one closed while the other runs, and 200 reopen/GC cycles. The Lua lifecycle test (memory-only cache) covers suspended coroutines and live closures across GC. |
| Cache storage | The persistent chunk cache is bounded by `LUANC_DYNCACHE_BUDGET` (allocated bytes, k/m/g suffixes; default 16 MiB; 0 disables persistence). An oversized cache is pruned once at first scan; a full cache admits only new entries that fit (no eviction churn, bounding peak and cumulative writes), and the C-toolchain fallback obeys the same budget (unpersisted modules are unlinked after `dlopen`). Official `constructs.lua` peak cache: 16.2 MB (16,556 KB sampled peak; 4,082 files, 2,041 `.so` entries), down from ~1.6 GB / 205,198 `.so` / 355,749 files on the previous checkpoint (>99% disk reduction; >98% file-count reduction); final cache after the run held 4,082 files (2,041 `.so` + `.hash` pairs), 4.0 MB of payload and 17 MiB allocated on disk. `runtime mismatch`/ABI/checksum/interrupted/concurrent contracts are unchanged, and new tests cover budget=0 and a tiny budget. |
| Official constructs | `constructs.lua` completes `OK` in 256 s under the 900 s timeout (previous checkpoint: 575 s), with peak RSS 103 MB (103,016 KB); 206,780 loads and 205,204 unique snippets, no test-suite special case. CI run `51660864209` `official-long` passes `constructs`, `gc` and `locals` 3/3 under 900 s. Soft construct profile: fastcompile mean 0.90 ms/chunk (parse 0.18, lower 0.15, x64 0.40, verify 0.06, resolve 0.05, fold 0.02; publish 0.058, jitopen 0.018, cache lookup 0.022), loader cache lookup ~0.00-0.03 ms, jitopen ~0.018 ms. The stretch target (120 s) is not claimed; the remaining cost is parse/lower/verify/emit CPU per unique chunk plus GC. |
| Native execution benchmark | `compiler/benchmarks/jit.lua --runs=3` on x86-64 (GCC 16, PUC 5.4.9, LuaJIT 2.1; median ms, warm chunk CPU for `dyn-*`, wall for other columns): totals PUC 1065.2, LuaJIT 763.9, LuaNC C AOT 1324.1, C-toolchain dynamic fallback 1157.5, direct JIT 1515.2; per-workload direct-JIT/C-AOT: fib 68.6/37.3, loop 325.5/205.3, table 98.2/94.4, string 20.6/25.4, closures 706.6/707.3, concat 86.9/89.7, gc 112.0/64.2, coroutines 20.0/25.4, parse 76.8/75.1. The direct JIT's win is compilation cost and resource footprint: cold unique chunk 2.632 ms CPU vs 121.42 ms wall for the C-toolchain fallback (startup 5.21 ms subtracted), AOT executables 210-228 KB, per-chunk JIT blob ~2.6 KB (constructs); warm execution is not claimed faster than the C backend/PUC (boxed helper calls vs C-optimized integer paths), and LuaJIT remains fastest. Source: `benchmarks/jit.lua`, `benchmarks/dynamic_host.lua`. |
| AArch64 direct backend | `backend/arm64/asm.lua` and `arm64/emit.lua` share the IR, verifier, metadata/helper ABI and `LNCJIT1` container with x86-64, using AAPCS64, x19 data base/x20 register window, fixed long branches, PC-relative data addressing, x16 helper dispatch, W^X mapping with `__builtin___clear_cache`, and version-3 blobs. `run_jit_backend_tests.lua` runs 23 programs (arithmetic, tables, loops, closures/upvalues, varargs, strings, metatables, errors, multi-return, `pcall`, bitwise, nested loops, arguments), malformed rejection, multi-state isolation and GC/reopen lifecycle under QEMU AArch64: **4/4** with the NDK static Bionic harness and **4/4** on x86-64. This validates cross-compilation to AArch64 + QEMU execution (Bionic static binary; emulated, not a physical Android device) and does not claim full AArch64 fastlib/dlopen dynamic loading, native ARM64 hardware, full Android application launch, or Apple MAP_JIT/entitlement support. |
| Binary chunks | Exact PUC Lua 5.4 differential fixture (`dynamic/binary_gen.lua` + `binary.lua`, compared byte-for-byte with PUC stdout): constants (int/float/negative/string/bool/nil), nested closures/upvalues, environment replacement, varargs, tables, stripped/unstripped metadata (`source`, `linedefined`, `lastlinedefined`, params/vararg/nups/upvalue names), errors, binary/text modes, reader functions in `"b"` mode, truncated/bad magic/bad version/empty/header-only inputs, and self `string.dump` round-trips all match the reference. Supported formats: `LNCBIN1` (own dynamic dumps) and PUC Lua 5.4 little-endian 8-byte bytecode only; PUC 5.1–5.3/5.5 and LuaJIT chunks are rejected. Malformed/truncated snapshots return nil plus an error string; recursion depth is capped at 200. `string.dump(f, true)` strips source/local/upvalue names while preserving line/parameter metadata (`lastlinedefined` fixed for JIT-loaded closures; C-AOT closures still report -1). |
| ABI / cache identity | `DYNABI` remains `luanc-dynamic-6` (public `lnc_value`/`lnc_state`/`lnc_frame` layouts and tags unchanged; additive `lnc_jit_fn_lastline` only). Runtime signature changed again; old dynamic modules and fastlibs are rejected and must be rebuilt. `LNCJIT1` version is 3 for both direct targets; x86-64/AArch64 cache keys are distinct (`lnc-jit-x64-2`/`lnc-jit-arm64-1`, architecture hashed). |
| Semantic limits | **L-033**: `errors.lua` exits 0 with every assertion passing; only the printed implementation-defined recursion depth differs (4,654 native C-stack calls vs 999,962 PUC value-stack calls). Both raise catchable `"stack overflow"` and recover; this is a permitted implementation-specific recursion limit, not a language semantic mismatch, and the oracle was not relaxed. **L-023**: `LUANC_GCSTATS=1` on the GC benchmark shows 99 collections in 12.8 ms total, max pause 0.21 ms at ~1.0 MB peak live heap; the collector remains stop-the-world mark-and-sweep (no real incremental/generational mode). **L-011**: `lastlinedefined` is now populated from JIT descriptors/PUC prototypes; C-stack temporaries, `getinfo 'r'`, hook varargs and C-AOT `lastlinedefined` remain documented. QA-003/QA-035/QA-036 remain as recorded in their historical verdicts (no new failure observed; not re-declared fixed without independent revalidation). |
| Tests | `run_tests.lua` 98/98 (reconciled: the 100 count is on the integration branch commit `6aac559`, where `fd437e8` added two `test_project.lua` alias/ambiguity tests for features absent from this branch; this branch has never had more than 98 tests and removed/renamed/skipped none). `run_differential.lua` 40/40; `run_project_tests.lua` 2/2; `run_dynamic_tests.lua` 7/7 (including binary chunks and executable lifetime; also GC stress); `run_dynamic_cache_tests.lua` 19/19 (including budget=0/tiny budget); `run_jit_backend_tests.lua` x64 4/4 and AArch64/QEMU 4/4; sanitizer JIT harness x64 4/4 under clang ASan+UBSan; sanitized dynamic tests 7/7 under clang ASan+UBSan (internal fastlib build unsanitized; host runtime/JIT sanitized); `run_dist_tests.lua` 12/12; strict `aot_audit.lua` passed. |
| CI | Baseline `007d5f4` run `51641267746`: Linux jobs and diagnostics passed; ASan dynamic failed on a 300 s fastlib-build timeout (fixed by stripping `LUANC_CFLAGS` only for the internal fastlib build; sanitizer still covers host/runtime/JIT) and macOS was cancelled. G14 run `51660864209` at `a067f4f`: **14/14 started Linux jobs success** (unit matrix, differential gcc/clang, ASan+UBSan + sanitized dynamic/JIT harness/GC stress, distribution, QEMU aarch64, Android Bionic + direct AArch64 JIT harness, TermLib PTY apps, diagnostics); `benchmarks` skipped on demand; macOS cancelled before any step by GitHub hosted-runner capacity (`not acquired by Runner of type hosted`, infrastructure not tests). Run `51665295924` at `f75dd7a` (after setting `LUANC_RUNTIME_DIR` for the script-command official oracle): **15/15 jobs success, including macOS (clang)**; `benchmarks (on demand)` skipped. Diagnostics `official-long`: `gc` and `locals` PASS; `constructs` exits 0 with all assertions passing and the adapter records `PASS_STDOUT_DIFF` only when the printed `math.random(0,1)` `_ENV.GLOB1` value (constructs.lua:348) differs from the parallel reference (clean PASS in run `51660864209`); `dynprofile-synth-native` soft `fastcompile` 0.329 ms/chunk, 18 compiles/20 loads, publish 0.425 ms (startup/one-off), jitopen 0.007 ms, cache 0.017 ms. The `native`-job official diagnostic now gets through `errors` (exit 0, only L-033 `PASS_STDOUT_DIFF` for 9,314 vs 999,962 recursion calls) and exposed one real run-time issue: `literals.lua` failed at `:125` because a run-time `load` chunk with a leading `#` was treated as a shebang (fastlib called the parser without `no_shebang`); fixed in the follow-up commit (fastlib now parses raw chunks with `no_shebang=true`; `loadfile` still strips the shebang) and `literals.lua` PASSes locally with the fix. |

## Last campaign (CI run 50936296155, pin b712999)

| Front | Result |
| --- | --- |
| Quality Lab inherited findings (17 cases) | **17 pass, 0 known, 0 new** |
| Quality Lab differential corpus | 100 checks: 86 ok, **0 new**, 14 known, 40 fixed |
| Official 5.4.9 suite (dynamic mode, -O1) | 21 files: 3 pass, 2 skip, 16 fail (diagnostic; tracked causes below) |
| Own differential corpus | all programs pass, including `19_weak`, `28_pack`, `29_qa_findings`, `30_meta_args`, `31_eph` |
| ASan/UBSan differential at `LUANC_GCSTRESS=1` | passes |
| Benchmark campaign (G8.5) | ran in the same pipeline; results in `STATUS.md` |

## Quality Lab findings

| ID | Finding | Status | Regression |
| --- | --- | --- | --- |
| QA-001 | `pairs` honoured `__pairs` into a 2-slot buffer (stack smash) | CORREGIDO | `pairs_metamethod`; the metamethod itself is 5.4 behaviour |
| QA-002 | `string.format("%q")` quoted numbers/booleans/nil | CORREGIDO | `06_strings` and the repro runner |
| QA-003 | `coroutine.wrap` lost the error object (nondeterministic) | CORREGIDO (repro OK; the corpus baseline still tracks it as FLAKY) | `06_coroutines` with repetitions |
| QA-004 | ephemeron cycle key<->value not collected | CORREGIDO | `19_weak` ephemeron variants, `31_eph` |
| QA-005 | `collectgarbage` result shapes and unknown options | CORREGIDO | `29_qa_findings` |
| QA-006 | standard-library surface incomplete | PARCIAL | `23_stdlib_inventory`: `package.loadlib` (L-020, Interop) and `package.searchers` (L-007) remain |
| QA-007 | `io.lines` ignored read formats | CORREGIDO | `25_io_read`, `29_qa_findings` |
| QA-008 | `os.date("*t")` returned a string | CORREGIDO | `29_qa_findings` |
| QA-009 | `utf8.offset` accepted a continuation byte / bad position | CORREGIDO | `29_qa_findings` |
| QA-010 | a semantic diagnostic lacked `:col:` | CORREGIDO | reports `:line:col:` now |
| QA-011 | valid `<close>` in a multi-assignment rejected | CORREGIDO | `15_close` |
| QA-012 | standard modules not resolvable by `require` | CORREGIDO | libraries in `package.loaded`; preloaded in the driver |
| QA-013 | `gsub` extra substitution after an empty match | CORREGIDO | `29_qa_findings` |
| QA-014 | `table.unpack` accepted an impossible range | CORREGIDO | `29_qa_findings` |
| QA-015 | `table.sort` accepted a bad order function / huge `__len` | CORREGIDO | `29_qa_findings`, reference quicksort |
| QA-016 | `table.insert` accepted a non-integer `__len` | CORREGIDO | `29_qa_findings` |
| QA-017 | valid program rejected: too many registers | CORREGIDO | local slots are reused after their scope; `check` compiles it and the repro runs it |

## By area

### Coroutines and error propagation
`20_coroutines` (nested yields, pcall/xpcall, errors, close, GC of
unreachable threads and cycles, non-yieldable boundaries).  QA-003 passes
with repetitions, but it was historically nondeterministic: the corpus
baseline keeps it as FLAKY until a longer campaign shows stability.

### Garbage collector, weak tables, ephemerons, finalizers
`09_gc`, `19_weak`, `21_finalizers`, `31_eph` and the Quality Lab corpus.
The GC trace of an isolated ephemeron program showed the root cause of
QA-004: a table constructor released its batch slots right after
`SETLIST` without clearing them, and this runtime scans the whole static
frame, so the stale value stayed reachable and resurrected the cycle
(`lnc_setlist` now clears what it consumed, like the reference popping
its stack).  CI runs the differential at `LUANC_GCSTRESS=200` and, under
ASan/UBSan, at `LUANC_GCSTRESS=1` (a full collection at almost every
allocation); that configuration has found and fixed real rooting bugs
(`io.lines` file object, unrooted temporaries in `lnc_openlibs`/`lnc_call`,
`pcall` result aliasing).  Finalizers under `GCSTRESS=1` may legally run
earlier than in the reference (the compiler can release a dead local
before the chunk ends), so their exact order is only contracted in the
normal run.

### Multiple results
`10_multi`, plus `pcall`/`xpcall` (results shifted before the status),
`table.pack/unpack`, `select`, varargs and method calls.  `next` and the
`ipairs` iterator return their final nil/index (the reference's result
counts), and `table.unpack` rejects impossible ranges.

### To-be-closed variables
`15_close` covers declaration order, error unwinding, error replacement,
`break`/`goto`, generic-for's fourth value, captured variables, nil/false
and non-closable values.  One `<close>` is allowed in any position of a
local list; a second one in the same list is rejected, like the reference.

### Module registry and loading
`22_static_load`, the manifest and project tests, the LuaMake contract
and Native Dynamic.  Every standard library is an entry of
`package.loaded`; `package.searchers` is not customizable and
`package.loadlib` is Interop's surface (L-007, L-020).

### Patterns and substitutions
`13_patterns`.  `gsub` keeps the end of the last accepted match and
returns the original string when nothing changed; `gmatch` applies the
same rule to empty matches.

### Formatting
`17_format` and `29_qa_findings`: `%q` serializes by type (hex floats,
decimal integers, nil/booleans by name), `%p` is the pointer form
(`(null)` for non-collectable values), `%a`/`%A` exist, and the
conversion-specification validation follows the reference (flags per
conversion, two digits of width/precision, no width starting with '0').

### Table operations
`05_tables` and `29_qa_findings`: `move`, the reference quicksort with
the invalid-order detection, `__len`-aware lengths and the `unpack`
range check.

### Mathematical functions
The full 5.4 math library (trigonometry, `exp`, `log` with its base
shortcuts, `deg`/`rad`, `modf` with the reference's integer part, `ult`,
`random*`, constants).  `26_math_lib` compares values and types at 14
digits (libm may differ in the last ulp across architectures).

### Date and time
`os.date("*t"/"!*t")` builds the field table (isdst absent when the system
does not know it), `os.time` with a table validates and normalizes it,
and `os.setlocale` maps the categories.  Covered by `29_qa_findings`,
`16_io_utf8` and `18_io`.

### UTF-8
The whole `utf8` library: `codes` returns the strict/lax iterator chosen at
creation, treats the control value as an unsigned position and rejects a
continuation byte as the first byte; `len` and `codepoint` validate their
positions; `offset` validates the initial position and the continuation
byte rule.

### Compiler diagnostics
`check` reports `:line:col:` for semantic errors, including the
register-limit diagnostic (which now points at the innermost expression)
and `too many local variables`.

## Remaining known differences

Tracked in the Quality Lab corpus at the last campaign:

- `06_coroutines`: QA-003, historically nondeterministic; passes with
  repetitions but the baseline keeps it until a long campaign.
- `12_env_load`: a rebound global `load` is not statically resolved
  (strict AOT contract, documented in `docs/contracts.md`).
- `23_stdlib_inventory`: `package.loadlib` and `package.searchers`.

Official suite (dynamic mode, -O1, in-process x86-64 JIT): `calls`, `locals` and `gc` PASS; `errors` exits 0 with every assertion passing and differs from PUC stdout only in the known L-033 stack-overflow call-count line (`PASS_STDOUT_DIFF`); `constructs` completes `OK` in 256 s locally and CI `official-long` passed `constructs`, `gc`, `locals` 3/3 under 900 s.  The adapter reports each file consistently without suite edits.
The adapter's report lists each file with its exact line.

Other documented differences:

- Runtime error messages have the residual variable-detail risks of
  L-010; the official `errors.lua` suite passes end to end in dynamic
  mode, including its C-argument probes and binary chunks.
- The `debug` library covers the functions listed in L-011; C-stack
  temporary visibility, `getinfo 'r'`, varargs in hooks and some
  `(temporary)` slot cases are documented gaps; official `locals.lua`
  passes in non-probe dynamic mode.
- Strict AOT creates no code at run time: `load`/`loadfile`/`dofile` of
  non-literal chunks return nil plus a message, and `string.dump` raises
  "unable to dump given function" (strict contract, L-026).  Dynamic
  builds implement `string.dump` and binary chunks.
- Native Dynamic on Linux x86-64 still pays per-unique-chunk frontend/
  emitter cost in process (L-038); no interpreter/VM or per-chunk C
  compiler is involved.  Non-x86-64 keeps the C-toolchain fallback.
- Dynamic loading is validated on Linux x86-64; the platform matrix is
  in `STATUS.md`.
- The GC is stop-the-world mark-and-sweep with no real incremental or
  generational mode, though its observable surface (including official
  `gc.lua`) matches the reference (L-023).
- Values in dead register slots are cleared by the operations that consume
  them (SETLIST) and by the statement scrub; a multi-result call whose
  extras exceed the scrub range can stay reachable until the slots are
  reused, which is a retention difference, not a wrong result.
