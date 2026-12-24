# Official errors.lua oracle investigation

- Pins: product `e56c1ec`, LuaNC `007d5f4`
- Reference exit: 0 (PUC stack-depth count: 999962, lines: 3)
- LuaNC exit: 0 (stack-depth count: 9314, lines: 3)
- Raw differing lines: **3**; only implementation-dependent stack-depth lines: **true**; normalized equal: **true**
- Raw stdout/stderr preserved as /home/runner/work/TermLib/TermLib/quality/.work/reports/q12-errors-oracle-raw-{ref,luanc}.{stdout,stderr}.

## Classification

The official test prints `(expected stack overflow after N calls)` after it
recursively triggers a catchable stack overflow. The Lua 5.4 reference manual
does not specify a maximum recursion depth or C-call stack size; a recursion
limit is implementation-dependent. Both runs exit 0 and every assertion
passes. The normalization rule replaces only exact lines matching
`^%(expected stack overflow after %d+ calls%)$` symmetrically on both sides; any other line or exit
difference remains a failure. This is not a semantic assertion waiver and
does not change historical Q9/Q11 baselines.

| Status | Check | Detail |
| --- | --- | --- |
| PASS | `reference.exit-0-assertions-pass` | rc=0 |
| PASS | `candidate.compile` | errors.O1.dynamic |
| PASS | `candidate.exit-0-assertions-pass` | rc=0 timeout=false |
| PASS | `raw-diff-only-implementation-stack-depth` | diff_lines=3 first=7 ref="(expected stack overflow after 999962 calls)" got="(expected stack overflow after 9314 calls)" |
| PASS | `normalized-comparison-equal` | rule: both sides substitute exact line '(expected stack overflow after <N> calls)' |
| PASS | `raw-outputs-preserved` | /home/runner/work/TermLib/TermLib/quality/.work/reports/q12-errors-oracle-raw-{ref,luanc}.{stdout,stderr} |

## Raw differing lines (first 10)

| Line | PUC | LuaNC |
| ---: | --- | --- |
| 7 | `(expected stack overflow after 999962 calls)` | `(expected stack overflow after 9314 calls)` |
| 8 | `(expected stack overflow after 999962 calls)` | `(expected stack overflow after 9314 calls)` |
| 9 | `(expected stack overflow after 999962 calls)` | `(expected stack overflow after 9314 calls)` |
