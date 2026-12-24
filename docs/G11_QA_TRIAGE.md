# G11.6: Quality Lab findings against the integration

Pins: TermLib integration branch (LuaNC G6 `82073ee` merged at `9e591d1`),
Quality Lab report `quality/reports/FINDINGS.md` (their pins: TermLib
`2f56c16`, LuaNC `34a754e`), oracle PUC Lua 5.4.9.

Every finding is in the LuaNC runtime, not in TermLib or LuaMake. They were
re-run here against the merged G6 native CLI; a `DIFF` means the reference
and the native output differ, not necessarily that the cause is the same as
the report's.

| ID | G6 state | Evidence (reference vs native) |
| --- | --- | --- |
| QA-001 | **FIXED here** (`05ee4eb`) | `pairs` honoured `__pairs` but wrote the 3rd result into a 2-slot array (stack smashing). The report's claim that 5.4 removed `__pairs` is wrong (only `__ipairs` was removed): the fix keeps the metamethod and sizes the buffer to 3. Differential case `compiler/tests/differential/pairs_metamethod.lua`. |
| QA-002 | reproduced | `0x1.8p+0 42 true` vs `"1.5" "42" "true"` |
| QA-003 | **not reproduced** (8 runs, -O1) | report: `false nil` instead of `false wrapped`, nondeterministic. Latent until proven otherwise; keep their test. |
| QA-004 | reproduced | `true` vs `false` (ephemeron cycle not collected) |
| QA-005 | reproduced | `true` / error / `generational` vs `0` / `0` / `0` |
| QA-006 | reproduced | 24 missing base/string/table/math/io/os/package functions |
| QA-007 | reproduced | `3` vs `bad argument #2 to 'read' (invalid format)` |
| QA-008 | reproduced | `table 1970` vs `string nil` |
| QA-009 | reproduced | `false initial position is a continuation byte` vs `true 3` |
| QA-010 | not re-run here | diagnostic without the documented `:col:`; owned by their fuzzer |
| QA-011 | reproduced | `1 3` vs compile error `to-be-closed variable must have a value` |
| QA-012 | reproduced | `require("math")`, `string`, `table`, `os`, `io`, `utf8`, `coroutine`, `package` all "module not found" |
| QA-013 | reproduced | `-a-b-c-d- 5` vs `-a--b--c-d- 7` (and `b*`) |
| QA-014 | reproduced | `false too many results to unpack` vs `true nil nil ...` |
| QA-015 | reproduced | `false invalid order function` / `false array too big` vs `true` / `true` |
| QA-016 | reproduced | `false object length is not an integer` vs `true` |

## Integration policy

- Only QA-001 is fixed on this branch: a stack overflow in the runtime that
  LuaMake itself links is a memory-safety blocker for any merge.
- The rest are LuaNC's own runtime semantics and belong to its G7. They are
  recorded here, not hidden, and the integration does not merge G7 until the
  LuaNC side reports them triaged.
- No finding touches TermLib's data sandbox, the object cache, the dynamic
  cache or the package repository: Quality Lab's security and native audits
  pass at the newer pins (`security-audit.md` 15/15, `native-audit.md`
  17/17 against LuaNC `82073ee`).
- No dependency on Interop's experimental SDK is introduced by G11. (There is
  no Interop worktree in this session; nothing of theirs was modified.)
