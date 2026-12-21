# G10.0 consolidation record

Facts at the start of G10, with where each one comes from. Nothing here is
re-derived from memory: commits are `git rev-parse`, runs are GitHub Actions
IDs, and counts are the output of the commands named.

## Checkpoints and worktrees

| Item | Value | Evidence |
| --- | --- | --- |
| TermLib `main` | `2f56c16` (clean, matches `origin/main`) | `git status -sb`, `git ls-remote origin refs/heads/main` |
| TermLib CI at that commit | run **50691490399**: 10/10 jobs success | `gh run view 50691490399` |
| LuaNC branch | `feat/lua-native-compiler` at `34a754e` (G5 checkpoint) | `git -C ../TermLib-luanc log -1`, `git ls-remote origin refs/heads/feat/lua-native-compiler` |
| LuaNC worktree | `../TermLib-luanc`, branch clean vs origin but with **uncommitted changes in `compiler/tests/vendor/luamake/`** (11 files) | `git -C ../TermLib-luanc status -sb`, `git diff --stat` |
| Remote tags | none | `git ls-remote --tags origin` |

The LuaNC worktree is read-only for this agent. Its uncommitted vendored
LuaMake changes are preserved, never reset or cleaned.

## 686 vs 687 tests

`686` was the six-family count before the last G9 regression block
(`before_clean`/`after_clean`). The final tree has 687; the final matrix ran
it on every family and passed. Direct evidence from the CI logs:

```
Lua 5.2  687 passed, 0 failed, 0 skipped
Lua 5.5  687 passed, 0 failed, 0 skipped
```

(job logs of run 50691490399). Local six-family run before that block:
686/686 on PUC 5.1.5, 5.2.4, 5.3.6, 5.4.9, 5.5.1 and LuaJIT.

## The seven G9 incompatibilities, confirmed

Each was re-run with the corpus runner after the fix, at its pinned commit.
Artifacts are downloaded under `~/Develop/.tmp/g9-corpus-*`.

| Project | Run | Class |
| --- | --- | --- |
| InfiniTensor_llaisys | 50678817201 | equivalent-build |
| lighttransport_LightUSD | 50678817201 | equivalent-build |
| Sean537_TC | 50678817201 | equivalent-build |
| shawn666liu_ftdc2c_ctp | 50678817201 | equivalent-build |
| ziyangfu_TinyNetFlow | 50678817201 | equivalent-build |
| AmethystAPI_Better-Inventory | 50678817201 | equivalent-build |
| star-hengxing_cpu_offline_renderer | 50680707891 | equivalent-build |

## Corpus numbers

- G9 campaign 50599035585: 93 examined, 10 Xmake-buildable, 3 equivalent,
  7 incompatible, 63 Xmake configuration failures, 20 both-fail, 0 missing,
  0 checkout mismatch, 0 infrastructure error, 0 timeout.
- Union of distinct repositories the reference Xmake built at least once
  across G5-G9: **30**, pinned in `corpus/g10_manifest.lua`.
- Deduplicated (repository, commit) entries at the G9 consolidation:
  115. Later selective runs add entries; no denominator is pooled.

## Contracts in force

| Contract | Where |
| --- | --- |
| Evaluator (data vs executable scripts, native integration point) | `docs/luanc.md`, `luamake/evaluator.lua`, `tests/test_evaluator.lua` |
| End-to-end LuaMake runtime for LuaNC | `tests/luanc_contract.lua` (22 checks) |
| Xmake compatibility matrix | `docs/xmake-compatibility.md` |
| LuaNC-side contracts and decisions | `../TermLib-luanc/compiler/docs/contracts.md`, `decisions.md` (D-###) |
| LuaNC limitations | `../TermLib-luanc/compiler/docs/limitations.md` (L-###) |

## Real limitations

From `docs/pending.md` and `compiler/STATUS.md`:

- LuaNC is not integrated into `main`; its dynamic backend is Linux-only in
  the validated campaigns, and running native TUIs still needs a terminal
  harness.
- Several of the 30 Xmake-buildable projects are not yet equivalent with
  luamake.
- The Studio first-run flake under concurrent load is an observation without
  an attributed cause.
- Long campaigns stay bounded; QEMU and cross-architecture runs are CI-only.
- Termux on the physical device was not revalidated.

## GitHub Actions artifacts and runs

| Run | Purpose | Result |
| --- | --- | --- |
| 50599035585 | G9 corpus, 93 projects, 4 shards | success |
| 50678817201 | selective re-run of the 7 fixed projects | success |
| 50679840930 | symmetric package env, first attempt (Xmake repo pull failed) | success, no package builds |
| 50680370914 | symmetric package env after the pull fix (Xmake asked for `-y`) | success, no package builds |
| 50680707891 | selective run with shared package repo and `-y` | success |
| 50683010971 | package-dependent batch (8) | success |
| 50683775520 | package-dependent batch (8) | success |
| 50685192993 | `acrlw`, `lona-cn` with 900 s configure | success |
| 50685522363 | remaining package candidates (6) | success |
| 50690349622 | final acquisition batch (6) | success |
| 50691490399 | final matrix on `2f56c16` | success, 10/10 jobs |
