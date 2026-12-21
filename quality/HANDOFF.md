# Handoff

## Where this lives

- Repository: `Leonisaurov/TermLib`, branch `feat/quality-lab`, worktree
  `../TermLib-quality`. Pull request #2.
- Everything is under `quality/`; product trees are read through materialized
  snapshots (`quality/scripts/setup.sh REF DIR`), never another agent's
  working tree.
- **No compile on the developer host**: `quality.yml` in GitHub Actions is the
  only executor (`quality/AGENTS.md`).

## Acceptance mechanism (round 2)

- `quality/scripts/provenance.lua` records the lab, TermLib, LuaNC and Interop
  commits, platform, configuration and tool versions before anything runs.
- Campaign steps use `quality/scripts/record.sh`; the **acceptance gate**
  (`quality/scripts/gate.lua`) is blocking and reads only this run's reports:
  NEW corpus/repro/official results, audit or PTY FAILs, fuzz crashes and
  sanitizer reports, and any missing report fail the job. XPASS entries and
  exploratory fuzz diffs are listed for triage.
- Baselines carry a **cause signature** (`module:debug`, `c-runtime`,
  `signal 6`): a different cause under the same coarse status is NEW. No level
  wildcards.
- Profiles: `quick` (PR), `standard` (push), `deep` (`quality-deep-*`), `all`
  (`quality-all-*`: every official file), `g11` (`quality-g11-*`), `interop`
  (`quality-interop-*`).

## Current evidence

Latest campaigns (each report pins its own commits):

| Campaign | Run | Revision | Result |
| --- | --- | --- | --- |
| standard | 50887142799 | LuaNC `353915b` | corpus **0 OK / 96 NEW**: the tip's runtime does not compile (QA-018) |
| g11 | 50888323359 | product `5158159` | distribution, real terminals, soaks, PTY 12/12 pass; **native contract, Studio E2E and TermLib suite fail** (QA-019..021) |
| deep-5 | 50752531559 | LuaNC `ec99150` | fully green; official suite 2 pass, 3 skip, 16 known |
| quick | PR #2 | varies | TermLib suite + corpus `-O1` + findings `-O1` |

## Findings (registry: `reports/FINDINGS.md`, 21 entries)

- QA-001..QA-016 inherited from LuaNC; QA-001 was corrected: `__pairs` is
  Lua 5.4 semantics (verified with PUC 5.4.9), only the 2-slot buffer is the
  bug; it is fixed in the integration branch (`05ee4eb`).
- QA-017 register limit (LuaNC).
- QA-018 the published LuaNC tip `353915b` does not compile its runtime.
- QA-019 G12 resolver test failure at `5158159`.
- QA-020 masked-interpreter contract modality invokes `lua5.4`.
- QA-021 Studio completion/diagnostics dialogs do not open.

## Recommendation (Q2.7)

**REJECT the integrated candidate `5158159` as-is; ACCEPT nothing as final
until the blockers are resolved.**

Blocking:

1. QA-019 - deterministic resolver failure in the product suite (G12).
2. QA-020 - the "no interpreter after bootstrap" claim fails in the masked
   modality.
3. QA-021 - Studio dialogs (may be timing; must be separated by repetition).
4. QA-018 - the LuaNC branch tip does not compile: it blocks LuaNC acceptance
   and the full official campaign.

Already passing at `5158159`: native distribution restore/relocate/use/
uninstall, real terminals, bounded soaks, PTY 12/12, and QA-001's fix.

## Not verified yet

- The full official campaign (`quality-all-*`): blocked by QA-018; needs a
  fixed LuaNC commit.
- The interop profile: implemented, never executed.
- Cross-platform (ARM64, Bionic, Windows): product `matrix.yml` only.
- Visual parity of the six apps (facts, not pixels).

## How to resume

```sh
gh run list --workflow quality.yml
git tag quality-g11-2 && git push origin quality-g11-2   # G11/G12 campaign
git tag quality-all-2 && git push origin quality-all-2   # full official suite
git tag quality-interop-1 && git push origin quality-interop-1
gh workflow run quality.yml -f profile=deep -f fuzz_count=500   # after merge to main
```

Locally (no builds): read `reports/`, edit, syntax-check with
`lua5.4 -e "assert(loadfile('quality/...'))"`, commit.
