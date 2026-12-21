# Handoff

## Where this lives

- Repository: `Leonisaurov/TermLib`, branch `feat/quality-lab`, worktree
  `../TermLib-quality` (base: TermLib main `2f56c16`). Pull request #2.
- Everything is under `quality/`; product trees are only read through
  materialized snapshots (`quality/scripts/setup.sh REF DIR`).
- Continuity rule: **no compile on the developer host** - `quality.yml` in
  GitHub Actions is the only executor (`AGENTS.md`).

## State at this handoff

Recovered from the previous agent: three commits (`f8edba3`, `a8af316`,
`50a1233`) plus uncommitted native/security/LuaMake audits. All were reviewed,
fixed where wrong (LuaMake incrementality now counts compiler invocations, the
Xmake differential no longer reads an exit code as a path, the fuzz generator
no longer emits `0.5 & 1`, the reducer keeps the diagnostic identity) and
committed.

CI (`quality.yml`, all green on `quality-deep-5`, run 50752531559, 14m57s;
LuaNC `ec99150`, product `2f35570`):

| Front | Result |
| --- | --- |
| TermLib suite | pass |
| Differential corpus (`-O0/-O1/-O2` + GC stress 50) | 100 checks, 0 new, 53-55 known |
| Inherited findings (48 checks, 3 levels) | 0 new |
| Native AOT audit | 17/17 |
| Security audit | 15/15 |
| LuaMake audit | 12/12 (Xmake differential included: both print `v=7`) |
| PTY application audit | 12/12 (idle CPU, input after timeouts, resize, termios, exit) |
| LuaNC PTY regression (terminal read after timeout) | pass |
| LuaNC PTY suite, six applications | pass |
| Official suite, default set | 2 pass, 3 skip, 16 fail (tracked) |
| Fuzz valid (seeded, 50 programs) | 202 runs, 6 failed: only seed 41 `COMPILE_ERROR` (QA-017, reduced and saved) |
| Fuzz invalid | 50 runs, 0 failed |
| Benchmarks | all checksums valid; LuaNC `-O1/-O2` near PUC, `-O0` 2-4x slower |

`quality/reports/FINDINGS.md` holds 17 findings (QA-001..QA-017), all in
LuaNC. `repro/baseline.txt` tracks known statuses, so a regression is `NEW`.

## Not verified yet

1. `official_all=true` (every official-suite file) was never dispatched.
2. Interop / LOVE-Native: no verifiable implementation exists (`interop/`).
3. Cross-platform (ARM64, Bionic, Windows): the lab runs on Ubuntu x86-64
   only; the product's own `matrix.yml` covers the rest.
4. The native-dynamic corpus (`corpus/dynamic/`) is not populated yet.

## How to resume

From a clean checkout:

```sh
git worktree add ../TermLib-quality feat/quality-lab
gh pr checks 2                  # quick profile of PR #2
git tag quality-deep-N && git push origin quality-deep-N   # deep profile
# after this workflow exists on main:
gh workflow run quality.yml -f profile=deep -f fuzz_count=500 -f official_all=true
```

Locally (no builds): read `reports/`, edit the lab, syntax-check with
`lua5.4 -e "assert(loadfile('quality/...'))"`, commit.

## Ownership of defects

All 17 findings are in LuaNC (runtime, standard library, pattern/table
libraries, coroutines, GC, diagnostics, module system, register allocation):
the LuaNC agent owns them. No confirmed defect is attributed to TermLib or
LuaMake; the LuaMake audit is green.

## Open decisions

- QA-001: size the result buffer of `pairs` (and check `outcap` on writes);
  `__pairs` stays, it is Lua 5.4 semantics.
- QA-012: register standard modules in the runtime or in the static resolver.
- QA-017: raise the register limit or free dead locals; report location.
- LuaNC's branch moves quickly: never quote a branch name as evidence, always
  the commit inside the report.
