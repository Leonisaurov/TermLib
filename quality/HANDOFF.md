# Handoff

## Q3 round (in progress)

Mission: prepare and execute the reproducible acceptance of the future
integrated alpha candidate, per component.

- **Pins** (`quality/pins/<profile>.pin`): product `f2c28b7` (G13),
  LuaNC `b712999` (exploratory: last green `luanc` CI is G7 `beba6cf`),
  Interop `83f0636` (I4). Provenance records the pin file and its sha256.
- **Reconciliation and the G13 CI failures investigated**: `REVISIONS.md`.
- **Acceptance criteria per component**: `ACCEPTANCE.md`.
- **Campaigns launched at `18b1655`**: `quality-all-4` (full official suite
  in strict AOT and Native Dynamic + fuzz + benchmarks + QA-003 flake rate),
  `quality-g11-4` (product campaign at the G13 tip), `quality-interop-2`
  (SDK + LÖVE Native job), plus the standard run on the push.

Results are triaged into `reports/FINDINGS.md` and the verdicts into
`ACCEPTANCE.md`.

## Where this lives

- Repository: `Leonisaurov/TermLib`, branch `feat/quality-lab`, worktree
  `../TermLib-quality`, pull request #2.
- Everything is under `quality/`; product trees are read through materialized
  snapshots (`quality/scripts/setup.sh REF DIR`), never another agent's
  working tree.
- **No compile on the developer host**: `quality.yml` in GitHub Actions is the
  only executor (`quality/AGENTS.md`).

## What this round added

- **Acceptance gate** (`quality/scripts/gate.lua`, blocking): reads only this
  run's reports and `record.sh` statuses. Missing report = failure, NEW
  corpus/repro/official = failure, audit/PTY FAIL = failure, fuzz
  crash/sanitizer = failure. XPASS and exploratory diffs are listed for
  triage. `quick`/`standard`/`deep` are separated from exploratory campaigns.
- **Provenance** (`quality/scripts/provenance.lua`): lab, TermLib, LuaNC and
  Interop commits, platform, configuration and tool versions, written before
  the tests and repeated in the run summary.
- **Exact product selection**: the product tree is always materialized and
  every product-dependent test uses `PRODUCT_ROOT` (TermLib suite,
  `bin/luamake`, PTY audit); LuaNC tests use `LUANC_ROOT`.
- **Baselines with cause signatures** (`module:debug`, `c-runtime`,
  `signal 6`, `fail:calls:21`): a different cause under the same status is
  NEW. No level wildcards.
- **Profiles**: `quick` (PR), `standard` (push), `deep` (`quality-deep-*`),
  `all` (`quality-all-*`), `g11` (`quality-g11-*`), `interop`
  (`quality-interop-*`).
- **Native Dynamic corpus** (8 programs) and **PTY audit** of the apps.
- **`lab.exec` pipeline fix**: `< /dev/null` no longer clobbers the stdin of a
  pipeline's last command.

## Campaign evidence

| Campaign | Run | Revision | Result |
| --- | --- | --- | --- |
| standard | 50899617358 | LuaNC `e0860e2` | gate PASS: 0 NEW everywhere |
| interop | 50899681408 | Interop `8082131`, LuaNC `7d9201a` | gate PASS: SDK suite, artifact audit, no-regression suite |
| g11 (twice) | 50888323359, 50894133684 | product `5158159` | gate REJECTS: QA-019, QA-020, QA-021 |
| all | 50908284891 | LuaNC `b88f697` | full official suite ran (32 files: 6 pass, 5 skip, 16 known, 4 newly reachable, `heavy` EXCLUDED); fuzz 200/0 valid and 50/0 invalid; benchmarks valid; Studio PTY failed (QA-026) |

## Findings

`reports/FINDINGS.md`: 27 entries. At LuaNC `e0860e2` (executed):

- Corrected: QA-001, 002, 005, 006, 008, 009, 010, 011, 012, 014, 015, 016,
  017, 018 (at `e0860e2`), plus QA-013 and QA-024 at a later tip
  (run 50918842467, promoted to mandatory).
- Pending in LuaNC: QA-004 (ephemeron), QA-007 (`io.lines`), QA-022 (`__eq`),
  QA-023 (`closure.lua` timeout), QA-025 (Native Dynamic scope leak), QA-026
  (native Studio startup).
- Nondeterministic: QA-003.
- Product side: QA-019 (G12 resolver), QA-020 (masked contract modality),
  QA-021 (Studio dialogs).

## Recommendation (Q2.7)

- **REJECT the integrated candidate `5019548`** (and any successor with the
  same failures) until QA-020 and QA-021 are resolved. QA-019 was fixed.
- **LuaNC branch**: accepted no longer blocks on compilation (QA-018 fixed),
  but remains **conditional** on QA-004/007/022/023/025/026/027.
- **Quality lab itself**: accepted - quick, standard and interop profiles pass
  their gate; g11/deep reject for the product reasons above.
- The last standard run at `b4e8289` was red only because the LuaNC tip moved
  again: the four corpus and seven official NEW results were all *progressions*
  (later failing lines, fixed `__eq`), triaged into the baselines, and
  `le.fallback` became QA-027. No regression was observed.

## Not verified

- G8: not published at the time of this handoff; the matrix covers the latest
  observed LuaNC revision (`OFFICIAL_MATRIX.md`).
- LÖVE-Native L1: audited only by the Interop agent's own CI, not re-run here.
- Cross-platform (ARM64, Bionic, Windows): product `matrix.yml` only.
- Visual parity of the apps; `heavy.lua` (resource-limit file, excluded).

## How to resume

```sh
gh run list --workflow quality.yml
git tag quality-g11-3 && git push origin quality-g11-3    # G11/G12 campaign
git tag quality-all-4 && git push origin quality-all-4    # full official suite
git tag quality-interop-2 && git push origin quality-interop-2
# after this workflow exists on main:
gh workflow run quality.yml -f profile=deep -f fuzz_count=500 -f official_all=true
```

Locally (no builds): read `reports/`, edit, syntax-check with
`lua5.4 -e "assert(loadfile('quality/...'))"`, commit.
