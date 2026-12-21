# Conformance with Lua 5.4

Reference: **PUC Lua 5.4.9** is the semantic oracle. Independent criteria:
the Quality Lab (`quality/reports/FINDINGS.md`, QA-001..QA-017), the
official 5.4.9 suite adapter (`quality/oracle/run_official.lua`), the
differential corpus (`compiler/tests/differential/*.lua`) and the Quality
Lab corpus (`quality/corpus/valid/*.lua`).

Status vocabulary:

- **CORREGIDO**: a fix exists and a regression test covers it.
- **POR VERIFICAR**: a fix exists but the regression has not run in CI yet.
- **PENDIENTE**: reproduces, no fix yet.
- **LIMITACIÓN**: documented in `docs/limitations.md`, not a silent gap.
- **NO REPRODUCIBLE**: the case does not fail on the current revision.

Compatibility is **not** declared complete while any verified difference
remains.

## Quality Lab findings

| ID | Finding | Status | Regression |
| --- | --- | --- | --- |
| QA-001 | `pairs` honoured `__pairs` into a 2-slot buffer (stack smash) | CORREGIDO | `pairs_metamethod` differential; the metamethod itself is 5.4 behaviour |
| QA-002 | `string.format("%q")` quoted numbers/booleans/nil | CORREGIDO | `06_strings` (`%q` of 1.5, 42, true, nil, mininteger, inf) |
| QA-003 | `coroutine.wrap` lost the error object (nondeterministic) | PENDIENTE | `06_coroutines` and the repro runner with repetitions |
| QA-004 | ephemeron cycle key<->value not collected | POR VERIFICAR | `07_weak_finalizers` |
| QA-005 | `collectgarbage` result shapes and unknown options | CORREGIDO | `29_qa_findings` |
| QA-006 | standard-library surface incomplete | PARCIAL | `23_stdlib_inventory`: everything listed is implemented except `package.loadlib` (L-020, Interop) and `package.searchers` (L-007) |
| QA-007 | `io.lines` ignored read formats | CORREGIDO en G7 | `25_io_read`, `18_io` |
| QA-008 | `os.date("*t")` returned a string | CORREGIDO | `29_qa_findings` |
| QA-009 | `utf8.offset` accepted a continuation byte / bad position | CORREGIDO | `29_qa_findings`, `11_utf8` |
| QA-010 | a semantic diagnostic lacked `:col:` | CORREGIDO | the parser keeps the name's column; `too many local variables` reports `:line:col:` |
| QA-011 | valid `<close>` in a multi-assignment rejected | CORREGIDO | `15_close` |
| QA-012 | standard modules not resolvable by `require` | CORREGIDO | libraries are registered in `package.loaded`; the driver treats them as preloaded |
| QA-013 | `gsub` extra substitution after an empty match | POR VERIFICAR | `29_qa_findings`; the loop follows the reference algorithm |
| QA-014 | `table.unpack` accepted an impossible range | CORREGIDO | `29_qa_findings` |
| QA-015 | `table.sort` accepted a bad order function / huge `__len` | CORREGIDO | `29_qa_findings` (reference quicksort with the order checks) |
| QA-016 | `table.insert` accepted a non-integer `__len` | CORREGIDO | `29_qa_findings` |
| QA-017 | valid program rejected: too many registers | POR VERIFICAR | local slots are reused after their scope; the case compiles (194 slots); the repro runner executes it |

## By area

### Coroutines and error propagation
Covered by `20_coroutines` (nested yields, pcall/xpcall, errors, close,
GC of unreachable threads and cycles, non-yieldable boundaries). Open:
QA-003, the loss of the error object through `coroutine.wrap`, which is
state-dependent and does not reproduce in isolated snippets.

### Garbage collector, weak tables, ephemerons, finalizers
`09_gc`, `19_weak`, `21_finalizers` and the Quality Lab corpus
(`07_weak_finalizers`, `08_gc`). CI runs the differential at
`LUANC_GCSTRESS=200` and, under ASan/UBSan, at `LUANC_GCSTRESS=1` (a full
collection at almost every allocation). That stress configuration has
already found and fixed real rooting bugs (io.lines file object, unrooted
temporaries in lnc_openlibs and lnc_call). Open: QA-004.

### Multiple results
`10_multi`, plus `pcall`, `table.pack/unpack`, `select`, varargs and
method calls. `table.unpack` now rejects impossible ranges like the
reference.

### To-be-closed variables
`15_close` covers declaration order, error unwinding, error replacement,
`break`/`goto`, generic-for's fourth value, captured variables, nil/false
and non-closable values. A single `<close>` is allowed in any position of
a local list (the reference rule); a second one in the same list is
rejected.

### Module registry and loading
`22_static_load`, the manifest and project tests, the LuaMake contract
and Native Dynamic. Every standard library is an entry of
`package.loaded`; `package.searchers` is not customizable and
`package.loadlib` is Interop's surface (L-007, L-020).

### Patterns and substitutions
`13_patterns` and the pattern library; `gsub` follows the reference loop.
Open: QA-013 verification.

### Formatting
`17_format` in the corpus; `%q` now serializes by type (hex floats, decimal
integers, nil/booleans by name) and rejects modifiers like the reference.

### Table operations
`05_tables`, `14_tables` and `29_qa_findings`: `move`, the reference
quicksort with the invalid-order detection, `__len`-aware lengths and the
`unpack` range check.

### Mathematical functions
The full 5.4 math library is implemented (trigonometry, `exp`, `log` with
its base shortcuts, `deg`/`rad`, `modf` with the reference's integer part,
`ult`, `random*` constants). `26_math_lib` compares values and types.

### Date and time
`os.date("*t")` and `os.date("!*t")` build the field table; `os.time` with
a table, `os.difftime` and `os.clock` are covered by `16_io_utf8`,
`18_io` and the official suite. Locale is exposed through `os.setlocale`.

### UTF-8
The `utf8` library is complete; `utf8.offset` now validates its initial
position like the reference.

### Compiler diagnostics
`check` reports `:line:col:` for semantic errors (including the
register-limit diagnostic, which reports the innermost expression).

## Known, documented differences

- Runtime error messages lack the reference's variable details (L-010).
- The `debug` library has `getinfo`/`traceback` only; no hooks, source
  maps or breakpoints (L-011).
- `package.searchers` is fixed; `package.loadlib` needs the Interop SDK
  (L-007, L-020).
- Strict AOT creates no code at run time: `load`/`loadfile`/`dofile` of
  non-literal chunks return nil plus a message (the strict contract in
  `docs/contracts.md`).
- Dynamic C loading is Linux-only; the platform matrix is in
  `STATUS.md`.
