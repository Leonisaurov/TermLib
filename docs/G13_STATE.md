# G13 state

Work branch: `integration/g10-luanc`. Nothing is merged into `main` and no
release is published without the owner's authorization.

## G13.0 - Reconciliation record

Observed at the start of the round (`git fetch --all`, `gh run list`):

| Component | Branch | Checkpoint given | Observed head | CI at the observed head |
| --- | --- | --- | --- | --- |
| Integration | `integration/g10-luanc` | `5019548` | `5019548` | `luanc` 50917786037 success, `matrix` 50917786165 success, `G10 integration` 50917776703 success |
| LuaNC | `feat/lua-native-compiler` | `84983ea` | `a2b3098` | `84983ea` is **not consolidated**: its `luanc` run 50921117859 failed (native differential gcc/clang, ASan+UBSan, macOS, cross aarch64). `a2b3098` is newer and still queued. |
| Quality Lab | `feat/quality-lab` | `3d7d9bc` | `3d7d9bc` | `Quality lab` workflow in progress at the start of the round; the last published recommendation (HANDOFF) rejects the product at `5158159` (QA-019, QA-020, QA-021). |
| Interop | `feat/luanc-interop` | `b8cbc2f` | `b8cbc2f` | `luanc-interop` 50909839422 success, `matrix` 50909839452 success: consolidated, not merged (experimental). |

Consequences:

- The last **consolidated** LuaNC checkpoint merged into the integration
  branch is still G7 (`f449d3c`, merged as `1924881`). G13.2 waits for a
  green LuaNC checkpoint; nothing failed is merged.
- Quality Lab's product findings (QA-019/020/021) were filed at `5158159`,
  before the G12 resolver rewrite; each one is re-checked at the current tip
  rather than assumed still open or already fixed.
- Interop's work stays isolated: its SDK is read, never imported.

## G13.1 - Dependency resolution

Changes at this checkpoint:

- **Deterministic choice**: `unresolved_name` breaks ties by name, so the
  result does not depend on `pairs()` order or on the declaration order of
  `add_requires`.
- **Constraint provenance**: every constraint records who asked for it
  (`project`, `beta 1.0`, `learned from a conflict`). Failure diagnostics now
  read `version conflict for gamma: >=2.0 (beta 1.0) and <2.0 (delta 1.0);
  available 2.0, 1.0`.
- **Validity invariant**: `resolve_graph` validates every solution it returns
  (root requirements plus each selected package's dependencies, optional
  deps allowed to be absent, host-provided build tools honored) and never
  returns the kept fallback solution when it fails. Exposed as
  `package.validate_graph`.
- **Tests** (`tests/test_package.lua`): contradictory transitive
  constraints, diamond intersection, partial versions in requirements,
  optional missing/present/then-hard, stale and fresh lockfile, satisfiable
  and unsatisfiable cycles, determinism and declaration-order independence.
  Every successful resolution in these tests is re-checked with
  `validate_graph`. 48 tests pass on Lua 5.4, Lua 5.5 and LuaJIT.
