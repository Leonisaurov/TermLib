# Handoff

## Where this lives

- Repository: `Leonisaurov/TermLib`, branch `feat/quality-lab`, worktree
  `../TermLib-quality` (base: TermLib main `2f56c16`).
- Everything is under `quality/`; product trees are only read through
  materialized snapshots.
- Continuity rule: no compile on the developer host - the CI workflow is the
  only executor (`AGENTS.md`, `quality.yml`).

## State at this handoff

Recovered and verified from the previous agent: three commits
(`f8edba3`, `a8af316`, `50a1233`) and uncommitted work (native, security and
LuaMake audits, `lab.compile` environment support). The recovered uncommitted
work was reviewed, fixed where wrong and committed.

Verified evidence (details in `reports/`, pins in `PINS`):

| Front | Revision | Result |
| --- | --- | --- |
| Differential corpus | LuaNC G5 | 100 checks: 44 OK, 56 known, 0 new |
| Differential corpus | LuaNC G6 | 100 checks: 46 OK, 53 known, 1 new (baseline typo, fixed), 1 fixed |
| Inherited findings | LuaNC G6 | 15 of 16 reproduce at `-O1`; QA-003 is nondeterministic (24/50 runs in the corpus executable, 20/20 in a standalone snippet) |
| Official suite (default set) | LuaNC G6 | 21 files: 2 PASS, 2 SKIP, 17 failed (compile errors from missing modules/stdlib, runtime asserts) |
| Native AOT audit | LuaNC G6 | 17/17 checks pass (strict AOT and Native Dynamic clearly distinct) |
| Security audit | LuaNC G6 | 15/15 checks pass |
| LuaMake audit | product `50a1233`, LuaNC G6 | 11 pass, 1 skip (Xmake differential: no xmake on host) |

Product code at `50a1233` equals `2f56c16`; `2f56c16` and `e56c1ec` differ
only in docs and the corpus manifest.

## Not verified yet (do this next)

1. **The CI workflow has never run.** The first push must be watched:
   `gh run watch` / the run page. Expect to iterate on environment details.
2. Deep campaigns: full official suite (`--all`), fuzzing with reduction,
   Xmake differential, benchmarks.
3. Applications end-to-end (Notes, Files, Monitor, DB Explorer, Log Viewer,
   Studio) through the existing PTY harness: not covered by `quality.yml` yet.
4. Interop/LOVE native prototypes: nothing verifiable exists yet (`Q10`).
5. The previous agent claimed 17 findings; only 16 stable IDs exist
   (QA-001..QA-016). The seventeenth was never documented and cannot be
   recovered; treat it as unknown until a new case appears.

## How to resume

From a clean checkout of the branch:

```sh
git worktree add ../TermLib-quality feat/quality-lab   # or the existing one
gh workflow run quality.yml -f profile=deep             # campaigns in CI
gh run watch                                           # then read the artifacts
```

Locally (no builds): read `reports/FINDINGS.md`, edit the lab, syntax-check
with `lua5.4 -e "assert(loadfile('quality/…'))"`, commit.

Materialize any revision for review:

```sh
quality/scripts/setup.sh <ref> quality/.work/luanc
```

## Ownership of defects

All 16 registered findings are in LuaNC (runtime, standard library, pattern
library, table library, coroutines, GC, diagnostics, module system): they
belong to the LuaNC agent. No confirmed defect is currently attributed to
TermLib or LuaMake; the LuaMake audit is green so far.

## Open questions / decisions

- Where should the missing standard modules (`require("math")`, ...) be
  fixed: runtime registry or static resolver? LuaNC owns the decision.
- QA-001 (`__pairs` overflow) needs a decision: drop `__pairs` for 5.4 parity
  or keep a compatibility mode with a correctly sized buffer.
- The Xmake differential needs a CI runner with xmake; only the deep profile
  installs it.
