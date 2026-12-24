# Quality lab local rules

- **Never compile or run builds on the developer host.** The lab's compiles,
  native runs, fuzz campaigns, official-suite runs and benchmarks run in GitHub
  Actions (`quality.yml`), not on the laptop. Locally you may read, edit,
  syntax-check with `lua5.4 -e 'assert(loadfile(...))'`, review reports and
  commit. (User rule, 2026-12-20.)
- Work only on this branch/worktree (`feat/quality-lab`, `../TermLib-quality`).
- Materialize revisions with `quality/scripts/setup.sh REF DIR`; never audit
  another agent's uncommitted working tree.
- Report pins are commits, never branch names.
