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
| `debug` library | getinfo (function argument, level 0, `u`/`t`/`n`), traceback, get/setmetatable (per type, numbers share), get/setupvalue, get/setlocal, upvalueid/upvaluejoin; no hooks, no varargs in getlocal, no `name`/`namewhat` |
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

Official suite (dynamic mode, -O1): 16 of 21 files still fail.  The
adapter's report lists each file with its exact line; the recurring
causes are the partial `debug` library, `load`/`dofile` inside the suite,
terminal/file specifics and the remaining differences above.  This run is
diagnostic: it is not a pass/fail gate.

Other documented differences:

- Runtime error messages lack the reference's variable details (L-010).
- The `debug` library has `getinfo`/`traceback` only (L-011).
- Strict AOT creates no code at run time: `load`/`loadfile`/`dofile` of
  non-literal chunks return nil plus a message (strict contract).
- Dynamic C loading is Linux-only; the platform matrix is in `STATUS.md`.
- Values in dead register slots are cleared by the operations that consume
  them (SETLIST) and by the statement scrub; a multi-result call whose
  extras exceed the scrub range can stay reachable until the slots are
  reused, which is a retention difference, not a wrong result.
