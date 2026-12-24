# Product candidate provenance

This file is a repository-root provenance record for the integrated
conventional product candidate. It is intentionally **not** in the TermLib or
LuaMake distribution member lists (`tools/dist.lua`), so recording these
hashes here does not change the archives and they remain exact for this
branch tree.

## Candidate identity

- Branch: `integration/g10-luanc`.
- Product Engineering candidate integrated: `feat/product-engineering` head
  `2c3eefa715ea3c94a8b4783632272d23ca75d9d3`, code commit
  `7a86ef07dce29c1b3d2cb1b6d3a92059273292b4` (transactional/recoverable
  installers, concurrency/lifecycle stabilization and tests).
- Integration merge: `0653e0166f60a2e0653483137c042b5bd3c8baeb` (`--no-ff`
  over integration base `79b4cc0f843703625baf041d4576785b3799e7db`; tree
  identical to validated `2c3eefa`).
- Integration-only packaging fix: `3e18505f14dca1268539ac8b974103df0bfa9984`
  (excludes generated `compile_commands.json` from source archives, adds the
  regression probe and CI archive-stability assertion).
- Documentation reconciliation commit: `8a869fe` (ledger, release criteria,
  Q13 repin handoff, product docs; does not change compiler/runtime ABI).
- Compiler subtree diff vs `79b4cc0`: empty; DYNABI 6 (`luanc-dynamic-6`),
  integrated runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`.
- Q9 historical, Q11 focused Linux x86-64 and Q12/Security Lab evidence are
  preserved unchanged. SEC-007 (High) and SEC-008 (Medium) remain CONFIRMED
  open for standalone LuaNC `007d5f4` Native Dynamic (Q13 Security Lab
  evaluates `b9ef892`, no verdict yet); Strict AOT and Native Dynamic remain
  rejected. LÖVE Android (`feat/love-android-native` `aa51255`/`2107035`) is
  an unintegrated experimental candidate. Independent product validation Q13
  is requested in `docs/Q13_PRODUCT_VALIDATION_REQUEST.md` and is pending;
  Quality Lab must repin its product revision from `133a110` to this
  integrated tree.
- No merge into `main`, no tag and no publication has been performed.

## Product Engineering CI provenance

Validated product branch candidate at exact `2c3eefa`:

| Run | Workflow / event | Evaluated commit | Result |
| --- | --- | --- | --- |
| `51666706397` | `matrix` / push | `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` | **success 10/10** (Lua 5.1–5.5, LuaJIT, Studio E2E, real terminals, ARM64 glibc, ARM64 Bionic/Termux) |
| `51666712992` | `G10 integration` / workflow_dispatch | `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` | **success 4/4** (native contract, distribution incl. `dist_product.py`, `reference_apps.py`, `native_install_check.py`, 45 budgets, Studio repeat, native distribution incl. reference via `luanc-run`) |

Previous product candidate `133a110` (historical) was validated by `matrix`
run `51659139693` (success 10/10) and `G10 integration` run `51659148941`
(success 4/4); `6e086ad` failed the ARM64 lock test in run `51656624959`
(fixed by `133a110` process pid), while its G10 run `51656632680` was
success 4/4. Artifacts from `51659148941`: `termlib-conventional-133a110...`
id `17797059340`, 2,596,033 bytes,
`sha256:eadb900211410f68b667ac37a893c59b8287af3961e42c9dbd105aee81601e60`;
`termlib-native-133a110...` id `17798856075`, 18,819,262 bytes,
`sha256:e2804dfd1cb9f7385ba4b7de5e4bf2271ba59cafcedfc2585084216cd437adc9`.

## Integrated head CI provenance

> Filled from the pushed integration head; this section is excluded from the
> distribution archives. Product branch evidence above remains valid for the
> integrated code tree because merge `0653e01` has a tree identical to
> `2c3eefa` and fix `3e18505`/docs `8a869fe` carry their own CI runs here.

- Pending push verification at integration head.

## Final integrated distribution archives

Built from the clean integrated tree with `lua5.4 tools/dist.lua package`
(reproducible: repeated runs and caller umasks `0022`/`0002` byte-identical;
sorted members, zero mtime/owner, umask-independent normalized modes;
excludes nested `build/`, `.luamake/`, `.xmake/`, `__pycache__`, bytecode and
generated `compile_commands.json`; `PRODUCT_PROVENANCE.md` itself is
excluded):

| Archive | Size (bytes) | Files (listed + MANIFEST) | Tar entries | SHA-256 |
| --- | ---: | ---: | ---: | --- |
| `termlib-0.5.0-dev.tar.gz` | 2,448,224 | 420 + 1 | 508 | `4dfae00ea937064efb5353487d42d167978bbb8f4e5a0c026f779246fdbc1152` |
| `luamake-0.5.0-dev.tar.gz` | 188,637 | 79 + 1 | 130 | `6a3f454aba3713c9d142352ce4f7d36fb7e8ab6db02ac93c29fbfbbc3d340963` |

`build/dist/SHA256SUMS` carries the same two digests. They are byte-identical
across repeated packaging and caller umasks, before and after
`tests/reference_apps.py`/budget re-packaging (integration fix `3e18505` and
the `g10.yml` stability assertion).

### Superseded product-branch hash correction

The Product Engineering record `394355f6...` (420 files, 2,432,778 bytes) for
`termlib-0.5.0-dev.tar.gz` was computed while two ignored generated
`examples/reference/{greeter,tasks}/compile_commands.json` files were present
in the working tree; a clean checkout packaged 418 files with a different
hash. Those files are now excluded, and the table above is the corrected
clean-tree value for this integrated docs tree. Historical hashes in older
documents remain historical only.

## Candidate validation evidence

Product branch local evidence (recorded in
`docs/HANDOFF_PRODUCT_ENGINEERING.md`):
- `lua5.4 tests/run.lua` — 781 passed, 0 failed, 0 skipped
- `lua5.4 compiler/tests/run_tests.lua` — 100 passed, 0 failed
- `lua5.4 compiler/tests/run_multistate.lua` — 2 passed, 0 failed
- `python3 tests/dist_product.py` — 49/49 checks pass (product branch; see
  integration correction below)
- `python3 tests/native_install_check.py` — 24/24 checks pass
- `python3 tests/studio_e2e.py` — 19/19 checks pass
- `python3 tests/studio_love_e2e.py` — 7/7 checks pass
- `python3 tests/studio_process_e2e.py` — 7/7 checks pass
- `python3 tests/pty_test.py` — 4 real-PTY scenarios pass
- `python3 tests/reference_apps.py` — 13 checks pass; LuaNC SKIP locally
- `python3 tools/check_product_budgets.py --repeat 2` — 45 passed, 0 failed
- `lua5.4 tests/soak.lua 10` / `tests/soak_luamake.lua 10` — OK / no orphan
- Full native distribution and compiler matrix are CI-validated (no heavy
  local native build on the development host).

Integration verification at fix `3e18505`:
- `python3 tests/dist_product.py` — all checks pass, including the generated
  `compile_commands.json` exclusion probe and archive byte-identity across
  usmasks/concurrency; locally the diff fix itself was committed as
  `3e18505`.
- Distribution archive regeneration at this docs tree: TermLib 2,448,224
  bytes / 420+1 files / 508 tar entries /
  `4dfae00ea937064efb5353487d42d167978bbb8f4e5a0c026f779246fdbc1152`;
  LuaMake 188,637 bytes / 79+1 files / 130 tar entries /
  `6a3f454aba3713c9d142352ce4f7d36fb7e8ab6db02ac93c29fbfbbc3d340963`;
  two runs under umasks `0022`/`0002` byte-identical; no excluded artifacts.
- Integration head full CI runs are recorded above once pushed; see
  `docs/INTEGRATION_LEDGER.md` and `docs/RELEASE_READINESS.md` for the
  component matrix, Q13 handoff and release criteria.
