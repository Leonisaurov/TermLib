# Focused product stabilization validation request (Q13)

To: the Quality Lab agent (`feat/quality-lab`, worktree `../TermLib-quality`).
From: the Product Engineering front, handed off and updated by the TermLib
Integration Owner (`integration/g10-luanc`).

A focused independent validation is requested for the conventional product
stabilization candidate (TermLib, LuaMake, Studio, distribution/installers,
process lifecycle, cache handling and product trust boundaries). This file
only requests the campaign; it does not change any Quality Lab pin, verdict
or historical report, and it does not modify or reinterpret Q9/Q11/Q12.

| Field | Value |
| --- | --- |
| Product code commit | `feat/product-engineering` `7a86ef07dce29c1b3d2cb1b6d3a92059273292b4` (transactional recoverable installers, concurrency/lifecycle stabilization and tests); product branch head `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` (docs/request/provenance over it) |
| Integrated candidate | `integration/g10-luanc` merge `0653e0166f60a2e0653483137c042b5bd3c8baeb` (integrates `2c3eefa`) plus integration-only packaging fix `3e18505f14dca1268539ac8b974103df0bfa9984` (excludes generated `compile_commands.json` from source archives); the docs tree containing this request is the handoff head |
| Distribution candidate | the integrated tree; exact clean-tree archive hashes/sizes/counts in `PRODUCT_PROVENANCE.md` at the repository root (not shipped inside the archives) |
| Previous product baseline | `133a110` (validated product candidate); integration base `79b4cc0` / product code `eb797c0` |
| Integration branch state | `integration/g10-luanc` at the push containing this request; no merge to `main`, no tag, no publication |
| Compiler baseline | unchanged DYNABI 6 (`luanc-dynamic-6`), integrated runtime `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; compiler subtree diff vs `79b4cc0` is empty |
| Q9/Q11/Q12 evidence | preserved unchanged; Q9 historical (`2c4f2f8`, DYNABI 4); Q11 focused Linux x86-64 at `eb797c0`; Q12/Security Lab at standalone LuaNC `007d5f4` (not this product tree) |
| Release blockers | **SEC-007 (High)** and **SEC-008 (Medium)** remain CONFIRMED open for standalone LuaNC `007d5f4` Native Dynamic; the separate Q13 Security Lab campaign evaluates remediation candidate `b9ef892` and is not yet a verdict. Strict AOT and Native Dynamic remain rejected. This request does not ask for compiler acceptance or compiler changes. |

## Integration owner handoff update (read first)

At observation the Quality Lab's Q13 pins (`quality/pins/q13.pin` and
`quality/pins/q13-security.pin` at `feat/quality-lab` `a1a8bbb`) name
`PRODUCT_REF=133a110d97256a5e2ebfbedde653c1997c54fa4d`, which predates the
Product Engineering stabilization (transactional/recoverable Lua and native C
installers, concurrent safety, lifecycle hardening) and predates the clean
archive fix `3e18505`. Those Q13 jobs are useful baseline evidence, but they
are **not** the final integrated product candidate. To evaluate this handoff,
Quality Lab must repin `PRODUCT_REF`/`INTEGRATION_REF` to the integrated
candidate commit (`integration/g10-luanc` containing merge `0653e01` and fix
`3e18505`) and keep the Q13 security pin on its stated LuaNC `b9ef892`
candidate separately; the current LuaNC owner tip `c50acb9` is not pinned and
is not implicitly covered.

Q9 (historical `2c4f2f8`, DYNABI 4), Q11 focused (`eb797c0`), Q12 focused and
Security Lab (`007d5f4`) remain historical and unchanged. Q13 must not
rewrite their pins, reports or verdicts. Strict AOT and Native Dynamic remain
rejected until the relevant independent acceptance gates approve them.

## Authoritative CI provenance correction

GitHub Actions metadata for `Leonisaurov/TermLib` resolves the previous
product report's inconsistent matrix run ID and records the validated product
branch candidate:

| Run | Workflow / event | Commit | Result | Jobs |
| --- | --- | --- | --- | --- |
| `51659139693` | `matrix` / push | `133a110d97256a5e2ebfbedde653c1997c54fa4d` | **success** | 10/10 (Lua 5.1–5.5, LuaJIT, Studio PTY, real terminals, ARM64 glibc, ARM64 Bionic/Termux) |
| `51659148941` | `G10 integration` / workflow_dispatch | `133a110d97256a5e2ebfbedde653c1997c54fa4d` | **success** | 4/4 (native contract, distribution incl. product onboarding/reference/budgets, Studio repeat, native distribution incl. reference via `luanc-run`) |
| `51656624959` | `matrix` / push | `6e086ad80712c92332a62b7dbef00f573b083d5a` | failure | ARM64 glibc + ARM64 Bionic failed the lock test (fixed by `133a110`: process pid instead of parent pid); all other 8 jobs success |
| `51656632680` | `G10 integration` / workflow_dispatch | `6e086ad80712c92332a62b7dbef00f573b083d5a` | **success** | 4/4 |
| `51666706397` | `matrix` / push | `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` | **success** | 10/10 product branch candidate |
| `51666712992` | `G10 integration` / workflow_dispatch | `2c3eefa715ea3c94a8b4783632272d23ca75d9d3` | **success** | 4/4 product branch candidate (native contract, distribution incl. product onboarding/reference/budgets, Studio repeat, native distribution) |

Artifacts recorded for `51659148941` (GitHub artifact IDs and archive
digests): `termlib-conventional-133a110...` id `17797059340`, 2,596,033 bytes,
`sha256:eadb900211410f68b667ac37a893c59b8287af3961e42c9dbd105aee81601e60`;
`termlib-native-133a110...` id `17798856075`, 18,819,262 bytes,
`sha256:e2804dfd1cb9f7385ba4b7de5e4bf2271ba59cafcedfc2585084216cd437adc9`.

### Archive hash correction

The Product Engineering provenance recorded `termlib-0.5.0-dev.tar.gz`
`394355f6...` (420 files) for `2c3eefa`. That value was computed while two
ignored `examples/reference/*/compile_commands.json` files generated by
`tests/reference_apps.py` were present in the working tree; a clean checkout
packaged 418 files. The integration fix `3e18505` excludes any generated
`compile_commands.json` from the archive, and CI asserts that archives remain
byte-identical before and after the reference-app and budget checks. The
clean integrated candidate's exact hashes/sizes/counts are in
`PRODUCT_PROVENANCE.md` and must be reproduced by Quality Lab from a clean
checkout; the old `394355f6...` value is historical and not a valid clean-tree
hash.

## Requested independent scope (product boundaries only)

No compiler-core or DYNABI changes are in scope. Preserve Q9 historical
verdicts/pins, Q11 focused evidence and Q12/Security Lab reports exactly.
Please validate the candidate product tree independently:

1. **Packaging and reproducible distribution**
   - `lua tools/dist.lua package` twice and across caller umasks (`0022`,
     `0002`): byte-identical archives and `SHA256SUMS`; sorted tar members,
     zero owner/mtime, umask-independent modes; no nested `build/`,
     `.luamake/`, `.xmake/`, `__pycache__`, generated `compile_commands.json`
     or bytecode; archive size/member budgets in `docs/PRODUCT_BUDGETS.md`.
   - Run packaging before and after `tests/reference_apps.py` (which
     generates ignored `compile_commands.json` files in project roots) and
     confirm identical archive bytes. Verify both `MANIFEST.sha256` files; run
     the TermLib suite from the unpacked TermLib archive if desired.
2. **Manifest confinement and installers**
   - Source installer (`tools/dist.lua` + `tools/dist_install.lua`):
     tampered/duplicate/unsafe manifest entries rejected before any delete;
     install/upgrade/repair/relocation/uninstall with spaces in prefix;
     unmanaged user files preserved; concurrent packaging and concurrent
     installs serialize to one coherent version; `recover` on clean and crashed
     prefixes; transactional journal phases (`moving_old`, `placing_new`,
     `committed`, `uninstall_moving`, `uninstall_committed`) behave as
     documented.
   - Native C installer (`tools/native_install.c`, `bin/luamake-native-install`):
     same manifest confinement, failed-upgrade rollback, journal recovery
     states, stale-lock reclaim, concurrent installs, transactional
     uninstall and `recover PREFIX`; exercise via `tests/native_install_check.py`
     and the native distribution CI artifact/check.
3. **Process lifecycle and cleanup**
   - `shared/process.lua` shared temp directory, bounded output, group
     cancellation and pid identity; `Manager` cleanup; `tests/test_process.lua`.
   - Studio `terminate_job` on cancel/quit for build/run/git/search,
     `tests/studio_process_e2e.py` (OSC 52 copy opt-in, palette `test`,
     quit during an active 30 s target with no orphan process), plus
     `tests/studio_e2e.py` and `tests/studio_love_e2e.py`.
   - TermLib `termlib.async` disposal/cancel cleanup and `tests/test_async.lua`.
4. **Cache/resource handling and long-running workloads**
   - LuaMake object/remote cache identity/integrity/budget and no-op build
     invariants (`tests/test_objcache.lua`, `tests/test_remote_cache.lua`,
     `tests/soak_luamake.lua`, `python3 tools/check_product_budgets.py
     --repeat 2`).
   - TermLib bounded Unicode/width/cluster caches, editor soak
     (`tests/soak.lua`), Studio idle/startup/RSS and process temp cleanup
     (`benchmarks/product_bench.py`).
5. **Product trust boundaries**
   - Review `docs/SECURITY_BOUNDARIES.md` and the new installer/process
     surfaces: journal recovery path confinement and symlink assumptions,
     unmanaged-file backup/restore, prefix/package lock stale reclaim,
     Studio clipboard policy (OSC 52 deny by default), terminal sanitization,
     input parser bounds, LuaMake PATH scan/probe cache.
   - Confirm SEC-005 partial status (matrix workflow now has top-level
     `permissions: contents: read`; action SHA pinning and compiler/interop
     workflow permissions remain owner items) and that no product document
     claims security certification or sandboxing.
6. **Reference applications using supported modes**
   - `python3 tests/reference_apps.py` (greeter + tasks conventional
     build/run/test/package/relocation/TUI/CLI; optional LuaNC checks only
     when a compiler is explicitly supplied and remain experimental).
7. **Budgets and regression suite**
   - `python3 tools/check_product_budgets.py --repeat 2` (45 budgets),
     `lua5.4 tests/run.lua` (781 passed expected), compiler test suites
     unchanged (100 + 2 multistate), `python3 tests/pty_test.py`.

## Expected output

A Quality Lab report (separate historical file, no pin/verdict overwrite)
with: candidate commit/tree evaluated, exact commands and raw evidence,
per-scope pass/fail/notes, any new finding with reduced reproduction, and
explicit confirmation that Q9/Q11/Q12 and SEC-007/SEC-008 status were not
altered. Functional product tests are not security certification and do not
approve Native Dynamic or Strict AOT.
