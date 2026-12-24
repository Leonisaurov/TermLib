# Official `errors.lua` oracle investigation

## Raw comparison (initial run 51643518704; re-confirmed final run 51653597309, job 159665479857)

- Reference: PUC Lua 5.4.8 (oracle) running hash-pinned
  `lua-5.4.9-tests/errors.lua` (`OFFICIAL.lock` sha256 verified).
- Candidate: LuaNC `007d5f4` compiled `errors.lua` in Native Dynamic mode
  (`-O1`) and executed it.
- Both exit **0**. Both pass every assertion in the test.
- Raw stdout differs in exactly **3 lines**:
  - PUC: `(expected stack overflow after 999962 calls)`
  - LuaNC: `(expected stack overflow after 9314 calls)`
- Raw stdout/stderr were preserved by `quality/compiler/errors_oracle.lua`:
  `q12-errors-oracle-raw-ref.{stdout,stderr}` and
  `q12-errors-oracle-raw-luanc.{stdout,stderr}` in the run artifact
  (final copies under `quality/reports/q12-evidence/long/`).
- Final Q12 run `51653597309` (lab `f5c2402`) re-confirmed the same values:
  6/6 oracle checks pass, PUC 999962 vs LuaNC 9314, 3 differing lines,
  normalized equal, raw outputs preserved.

## Authoritative semantics and classification

`errors.lua` intentionally recurses `auxy()` until a catchable stack overflow
is raised, counts the iterations and prints
`(expected stack overflow after N calls)`. The PUC Lua 5.4 reference manual
defines stack-overflow behavior as a catchable error but does not specify a
fixed Lua/C recursion depth; `LUAI_MAXCCALLS`, C stack size, frame layout and
call architecture are implementation details. Therefore `N` is an
implementation-dependent observable, not a semantic Lua value:
- LuaNC's native calls use C frames (documented `L-033`), so its recursion
  limit is ~9.3k versus PUC's ~1M value-stack limit.
- Both implementations produce a catchable `"stack overflow"` error (the
  assertions verifying this passed); the difference is the printed count,
  not an assertion failure or a lost error object.

This is **not** a test oracle/harness comparison problem in the sense of a
wrong test: the official file is run unmodified and its raw output preserved.
It is a legitimate implementation-dependent stack-depth line; treating it as
a general stdout mismatch would force an implementation to copy PUC's
recursion architecture rather than test Lua semantics. It is also not a
remaining compiler correctness defect for a defined Lua semantic, though the
`L-033` depth gap remains a documented architecture limitation and a future
optimization (iterative call architecture) if desired.

## Documented normalization rule (applied symmetrically)

`quality/oracle/run_official.lua` normalizes **only exact lines** matching:

```
^%(expected stack overflow after %d+ calls%)$
```

on **both** reference and candidate stdout before comparing. Every other line,
line count/order, exit code and assertion still must match. The raw output is
still preserved by `errors_oracle.lua`; normalization does not hide a missing
stack-overflow error because the official assertions and exit status check it,
and a missing/extra line remains a difference. Historical Q9/Q11 baselines and
verdicts were not rewritten or regenerated.

Result: `errors.lua` is classified as passing its semantic assertions with an
implementation-dependent stack-depth count line (raw diff preserved). This
does not close QA-003/035/036 and does not change the historical Q9/Q11
verdicts or baseline files.
