# G9 handoff

Status: G9-Final consolidation. This file records the state at the checkpoint;
it does not claim more than the matrix in [matrix.md](matrix.md).

## What G9 delivered

- **Corpus**: the G9 CI campaign (run 50599035585) examined 93 authentic
  Xmake projects in four shards. Under those conditions 10 were buildable
  with the reference Xmake, 3 built equivalently with luamake and 7 were
  incompatible. All 7 incompatibilities were traced from the full logs and
  fixed as general Xmake features, each with a selective re-run:
  `ftdc2c_ctp` (exact library names), `Better-Inventory` (`os.is_file`),
  `LightUSD` (`$(projectdir)`), `TC` (rule `on_load`), `llaisys`
  (`set_installdir`), `cpu_offline_renderer` (`is_host`, wildcard `os.cp`) and
  `TinyNetFlow` (empty project is a no-op). Details and the consolidated
  numbers are in [external-projects.md](external-projects.md).
- **Six Lua families**: 686 tests, 0 failed on PUC 5.1.5, 5.2.4, 5.3.6,
  5.4.9, 5.5.1 and LuaJIT. The 5.2 run found a real sandbox escape in
  `load_data` (it ran serialized data in the global environment because 5.2
  ships `loadstring` without `setfenv`); it is fixed.
- **Performance**: file globbing listed the whole tree for every pattern; it
  now walks only the pattern's literal prefix. Loading the TermLib project
  went from 5.2 s to 2.5 ms and `luamake build` back to 62 ms.
- **LuaNC contract**: [luanc.md](luanc.md) documents the evaluator contract;
  `tests/test_evaluator.lua` is the data-vs-scripts contract and
  `tests/luanc_contract.lua` is a 22-check end-to-end contract (load,
  includes, hooks, build, run, test, install/uninstall, packages, dependency
  resolution, incremental builds) the compiler agent can reuse unchanged.
  Nothing from the LuaNC branch is merged into main.
- **Distribution**: internal 0.5.0-dev candidates for TermLib and luamake with
  per-file SHA-256 manifests; see [distribution.md](distribution.md).
- **Studio**: keybindings, persisted panels and crash recovery are in; the
  PTY end-to-end test passes at this checkpoint.

## Evidence

- `tests/run.lua` on six families: 686 passed, 0 failed, 0 skipped.
- `tests/luanc_contract.lua`: 22 passed, 0 failed.
- `python3 tests/pty_test.py`: 4/4; `python3 tests/studio_e2e.py`: all stages.
- `lua examples/repository/demo.lua`: 12 steps, 0 failed.
- Corpus consolidation: `lua tools/corpus_consolidate.lua <files...>`.
- Distribution archives: `build/dist/`, verified from an isolated directory.

## Still open

- The acquisition goal of 30 distinct Xmake-buildable repositories is
  reached (30, union across campaigns; see
  [external-projects.md](external-projects.md)). Many of those are
  Xmake-buildable while luamake still fails on them: that compatibility work
  is the next round, not done here.
- LuaNC is not integrated into main.
- The Studio first-run flake under concurrent load is still only an
  observation.
- Long campaigns remain bounded.

## How to resume

```sh
git pull
lua tests/run.lua
lua tests/luanc_contract.lua
lua tools/dist.lua package && lua tools/dist.lua verify <unpacked tree>
```

The last checkpoint archive is regenerated with `tools/checkpoint.sh G9-Final`;
the manifest and checksum are tracked, the archive itself is local-only.
