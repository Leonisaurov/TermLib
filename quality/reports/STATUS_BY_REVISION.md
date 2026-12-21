# Findings by revision (Q2.0)

Classification per finding after re-running the inherited cases:

- **pending**: reproduced at the revision, still open.
- **fixed**: no longer reproduces / corrected in that tree.
- **nondeterministic**: reproduces only some runs; counts are recorded.
- **documented**: the product documents the limitation (L-xxx).
- **not reproducible**: could not be reproduced at any revision.

Evidence: `corpus-g5.*`, `corpus-g6.*`, `repro-standard.*` (LuaNC `ec99150`),
`corpus-353915b-broken.*`, and the G11 handoff for the integration branch.
A cell marked *not executed* is exactly that, never a pass.

| QA | G5 `34a754e` | G6 `82073ee` | G7 `ec99150` | Tip `353915b` | Integration `96d8c38` | Classification |
| --- | --- | --- | --- | --- | --- | --- |
| QA-001 `__pairs` overflow | CRASH | CRASH | CRASH | unclassifiable (QA-018) | fixed by `05ee4eb` (static: `base[3]` + `outcap`), execution pending | fixed in integration, pending in LuaNC |
| QA-002 `%q` types | diff | diff | diff | unclassifiable | not executed | pending |
| QA-003 `wrap` error object | flaky | flaky | flaky (3/3 pass in one run, 24/50 fail on the corpus binary) | unclassifiable | not executed | nondeterministic |
| QA-004 ephemeron cycle | diff | diff | diff | unclassifiable | not executed | pending (L-008 claims resolved) |
| QA-005 `collectgarbage` | diff | diff | diff | unclassifiable | not executed | pending |
| QA-006 stdlib surface | diff | diff | diff | unclassifiable | not executed | pending; partly documented (L-007) without the exact list |
| QA-007 `io.lines` formats | diff | diff | diff | unclassifiable | not executed | pending |
| QA-008 `os.date("*t")` | diff | diff | diff | unclassifiable | not executed | pending |
| QA-009 `utf8.offset` | diff | diff | diff | unclassifiable | not executed | pending |
| QA-010 diagnostic column | no col | no col | no col | unclassifiable | not executed | pending |
| QA-011 `<close>` multi-assign | compile | compile | compile | unclassifiable | not executed | pending (L-009 claims resolved) |
| QA-012 `require` stdlib | compile | compile | compile | unclassifiable | not executed | pending (L-003/L-007 describe the cause) |
| QA-013 `gsub` empty match | diff | diff | diff | unclassifiable | not executed | pending |
| QA-014 `table.unpack` range | diff | diff | diff | unclassifiable | not executed | pending |
| QA-015 `table.sort` checks | diff | diff | diff | unclassifiable | not executed | pending |
| QA-016 `table.insert` len | diff | diff | diff | unclassifiable | not executed | pending |
| QA-017 register limit | not found yet | not found yet | COMPILE_ERROR (fuzz seed 41, found at `9015d7a`) | unclassifiable | not executed | pending |
| QA-018 broken runtime C | n/a | n/a | n/a | CONFIRMED (does not compile) | not executed | pending at this revision |

## Notes

- The G7 column is a single good run of the LuaNC branch; `beba6cf` itself was
  not re-run separately before the branch moved to `353915b`.
- `353915b` cannot classify anything: the runtime C does not compile
  (QA-018). Every result there is `COMPILE_ERROR` noise.
- QA-003 is never "fixed" by a passing run: the corpus binary failed in 24 of
  50 runs, so it stays nondeterministic until the cause is fixed.
- QA-001's fix exists only in the integration branch; the standalone LuaNC
  branch still had the 2-slot buffer at G7.

## Update: LuaNC `1c1ec00` (standard run 50893984444)

- **Corrected** (repro cases pass at `-O0/-O1/-O2`): QA-001, QA-002, QA-005,
  QA-006, QA-008, QA-009, QA-010 (diagnostic now has `:line:col:`), QA-011,
  QA-012, QA-014, QA-015, QA-016, QA-017, QA-018 (runtime compiles).
- **Pending**: QA-004, QA-007, QA-013.
- **Nondeterministic**: QA-003.
- **New**: QA-022 (`__eq` first operand), QA-023 (`closure.lua` > 120 s).
- **Product side** at `5158159`: QA-019, QA-020, QA-021.
- Baselines were promoted (fixed cases removed from the XFAIL list, so they
  are now mandatory) and the official baseline was regenerated with cause
  signatures from that run.
