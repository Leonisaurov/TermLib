# Product candidate provenance

This file is a repository-root provenance record for the final
product-engineering stabilization candidate. It is intentionally **not** in
the TermLib or LuaMake distribution member lists (`tools/dist.lua`), so
recording these hashes here does not change the archives and they remain
exact for this branch tree.

## Candidate identity

- Branch: `feat/product-engineering`
- Candidate code commit: `9fb3928ea7323195166885f75da09edc7b1b4d1d`
  (transactional/recoverable installers, concurrency/lifecycle stabilization
  and tests) plus the documentation/request/provenance tree containing this
  file.
- Integration base: `79b4cc0f843703625baf041d4576785b3799e7db` (`integration/g10-luanc`);
  ancestor of this branch. `origin/main` is `e56c1ec5d51e65ecf9ad07fe724aa3e66c8debc9`
  (untouched; no merge/tag/release).
- Compiler subtree diff vs `79b4cc0`: empty; DYNABI 6 (`luanc-dynamic-6`),
  integrated runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`.
- Q9 historical, Q11 focused Linux x86-64 and Q12/Security Lab evidence
  preserved unchanged. SEC-007 (High) and SEC-008 (Medium) remain CONFIRMED
  open for standalone LuaNC `007d5f4` Native Dynamic; Strict AOT and Native
  Dynamic remain rejected. Independent product validation requested in
  `docs/Q13_PRODUCT_VALIDATION_REQUEST.md`.

## Verified CI provenance (previous product candidate `133a110`)

Authoritative GitHub Actions metadata for `Leonisaurov/TermLib` resolves the
inconsistent matrix run ID from the earlier report:

| Run | Workflow / event | Evaluated commit | Result |
| --- | --- | --- | --- |
| `51659139693` | `matrix` / push | `133a110d97256a5e2ebfbedde653c1997c54fa4d` | **success 10/10** (Lua 5.1–5.5, LuaJIT, Studio PTY, real terminals, ARM64 glibc, ARM64 Bionic/Termux) |
| `51659148941` | `G10 integration` / workflow_dispatch | `133a110d97256a5e2ebfbedde653c1997c54fa4d` | **success 4/4** (native contract, distribution incl. onboarding/reference/budgets, Studio repeat, native distribution incl. reference via `luanc-run`) |
| `51656624959` | `matrix` / push | `6e086ad80712c92332a62b7dbef00f573b083d5a` | failure: ARM64 glibc + ARM64 Bionic lock test (fixed in `133a110`: use Lua process pid, not parent pid); other 8 jobs success |
| `51656632680` | `G10 integration` / workflow_dispatch | `6e086ad80712c92332a62b7dbef00f573b083d5a` | **success 4/4** |

Artifacts from run `51659148941`:

- `termlib-conventional-133a110d97256a5e2ebfbedde653c1997c54fa4d`, id
  `17797059340`, size 2,596,033 bytes, digest
  `sha256:eadb900211410f68b667ac37a893c59b8287af3961e42c9dbd105aee81601e60`
- `termlib-native-133a110d97256a5e2ebfbedde653c1997c54fa4d`, id
  `17798856075`, size 18,819,262 bytes, digest
  `sha256:e2804dfd1cb9f7385ba4b7de5e4bf2271ba59cafcedfc2585084216cd437adc9`

## Final candidate distribution archives

Built with `lua5.4 tools/dist.lua package` (reproducible: sorted members,
zero mtime/owner, umask-independent modes; excludes nested `build/`,
`.luamake/`, `.xmake/`, `__pycache__`, bytecode):

| Archive | Size (bytes) | Files (listed + MANIFEST) | Tar entries | SHA-256 |
| --- | ---: | ---: | ---: | --- |
| `termlib-0.5.0-dev.tar.gz` | 2,432,721 | 420 + 1 | 508 | `738895420136a796e69f05f7d5574bee2667c3e875a61287bf8bc22d95018395` |
| `luamake-0.5.0-dev.tar.gz` | 186,435 | 79 + 1 | 130 | `aa0155519b633844af9d2d3bae790e029e7c17e24b6952fdeb24bdf2ab51197d` |

`build/dist/SHA256SUMS` carries the same two digests. These hashes are
byte-identical across repeated packaging and caller umasks; the archives
exclude `PRODUCT_PROVENANCE.md` itself.

## Candidate validation evidence (local tree before push)

- `lua5.4 tests/run.lua` — 781 passed, 0 failed, 0 skipped
- `lua5.4 compiler/tests/run_tests.lua` — 100 passed, 0 failed
- `lua5.4 compiler/tests/run_multistate.lua` — 2 passed, 0 failed
- `python3 tests/dist_product.py` — 49/49 checks pass (umask reproducibility,
  metadata, manifests, upgrade/repair/user files, tamper rejection, concurrent
  packaging/installs, recover CLI, uninstall/reinstall)
- `python3 tests/native_install_check.py` — 24/24 checks pass (C installer
  journal recovery, failed-upgrade rollback, unsafe manifest, concurrent
  installs, uninstall)
- `python3 tests/studio_e2e.py` — 19/19 checks pass
- `python3 tests/studio_love_e2e.py` — 7/7 checks pass
- `python3 tests/studio_process_e2e.py` — 7/7 checks pass (OSC 52 copy,
  palette test, quit during active run, no orphan process)
- `python3 tests/pty_test.py` — 4 real-PTY scenarios pass
- `python3 tests/reference_apps.py` — 13 checks pass; LuaNC SKIP locally
  (no local compiler; optional/experimental)
- `python3 tools/check_product_budgets.py --repeat 2` — **45 passed, 0 failed**
- `lua5.4 tests/soak.lua 10` — OK, heap growth 0.49–0.68 MB
- `lua5.4 tests/soak_luamake.lua 10` — OK, every scenario passed, no orphan
- `python3 benchmarks/product_bench.py --repeat 3 --json` (host caveat):
  LuaMake no-op 27.9 ms, 0 compiler calls/0 rewrites; TermLib full-paint
  1241 us, diff 890 us, headless frame 3871 us, idle 0.545 us/tick; Studio
  startup 76.7 ms, idle 60 ms/2 s, RSS 6816 KB; realistic app 181.8 ms.
- `python3 tests/native_install_check.py` compiles the small C installer for
  local regression tests; the full native distribution remains CI-validated
  in the `G10 integration` native-distribution job (no heavy local native
  build).
