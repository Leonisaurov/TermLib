# Product engineering handoff

> **Integration status (2026-12-24 UTC).** This candidate is integrated into
> `integration/g10-luanc` by merge
> `0653e0166f60a2e0653483137c042b5bd3c8baeb` (tree identical to the validated
> product head `2c3eefa715ea3c94a8b4783632272d23ca75d9d3`, code
> `7a86ef07dce29c1b3d2cb1b6d3a92059273292b4`) plus the integration-only
> packaging fix `3e18505f14dca1268539ac8b974103df0bfa9984` that excludes
> generated `compile_commands.json` from source archives. Current status,
> criteria and Q13 handoff are in `INTEGRATION_LEDGER.md`,
> `RELEASE_READINESS.md` and `Q13_PRODUCT_VALIDATION_REQUEST.md`. The
> original handoff below is preserved; its archive hash table was corrected
> as noted in `PRODUCT_PROVENANCE.md` (the recorded `394355f6...` was
> contaminated by two ignored generated `compile_commands.json` files).

Branch: `feat/product-engineering`, based on validated integration candidate
`79b4cc0` (product code `eb797c0`). The branch does not touch the
compiler-core, Android or Quality Lab branches, and does not change the
compiler/runtime ABI or any Q9/Q11 evidence. Integration compatibility was
checked against the latest remote state:

- `origin/integration/g10-luanc` is still `79b4cc0` (equal to this branch's
  merge base and ancestor of `HEAD`); no integration drift or merge conflict.
- `origin/main` is `e56c1ec` (ancestor of the base); no main/tag/release
  changes are made here.
- Compiler subtree diff vs `79b4cc0` is empty (`git diff --stat 79b4cc0 --
  compiler`); DYNABI 6 (`luanc-dynamic-6`), runtime signature
  `e15efcb726b4e995` and header `ce4f032c1d64eb6c` are unchanged.
- Other fronts (`feat/love-android-native`, `feat/quality-lab`) may advance
  independently; this branch does not modify them. Q9/Q11 pins and verdicts
  remain as recorded in `docs/INTEGRATION_LEDGER.md`.

## Round 2 objectives and implemented work

### 1-2. Integration compatibility and mandatory distribution CI

- `tests/dist_product.py` is a self-contained integration check: packages
  under caller umasks `0022`/`0002` and verifies byte-identical archives,
  sorted/normalized tar members, no absolute/`..` paths, deterministic
  `SHA256SUMS`, manifest verification, archive size/member budgets, install
  into a prefix with spaces, init/build/run/test/package/relocation/inspect,
  v2 upgrade (changed/new/removed files, user files preserved), original-tree
  repair, tampered-manifest rejection before any deletion, uninstall to only
  user files/empty prefix and reinstall.
- Wired into the `g10.yml` distribution job together with
  `tests/reference_apps.py` and `tools/check_product_budgets.py`. No new
  workflow or redundant matrix job was added.
- Found and fixed a real archive bug: the previous `(^|/)` Lua pattern did
  not match nested path components, so `apps/*/build`, `examples/.../build`
  and `.luamake` caches leaked into `termlib-*.tar.gz` (8.73 MB / 511
  members). `tools/dist.lua` now checks whole path components; the archive is
  ~2.42 MB / 503 members and `tests/dist_product.py` fails if artifacts return.

### 3. LuaMake incremental builds, dependency tracking, filesystem/process/no-op latency

- `luamake/cache.lua`: 128-bit digest in one pass, new `hashes()` computing
  the 32-bit hash and 128-bit digest together; values are identical to the
  original algorithms (reference test in `tests/test_luamake.lua`).
- `luamake/build.lua`: one read/one pass per source/header (`file_material`),
  compile flags cached per target/language, source flag text cached per
  build, object directories checked once; depfile parser jumps between
  special bytes (3000 paths 32.3 -> 7.8 ms) with identical escaping
  semantics. Signatures/identities remain content-based; no mtime shortcuts
  were introduced.
- `luamake/toolchain.lua`: pure-Lua PATH scan (`command -v` fallback),
  lazy/combined host probe (`uname -sm` only when os/arch are read).
- `luamake/lock.lua`: parent pid from `/proc/self/stat` on Linux (shell
  fallback elsewhere).
- `shared/process.lua`: one private `mktemp -d` base per Lua process, unique
  per-job files, shell-free `os.remove` cleanup, base removed when the last
  job cleans up, `Manager:poll` auto-cleanup, lazy `/proc` identity read
  (status checked first).
- `luamake/scheduler.lua`: adaptive sleep from 5 ms to 50 ms while no job
  finishes (fewer `sleep` shells on long compiles, fast completion).
- Correctness under toolchain/environment changes preserved: new regression
  test changes `CPATH` in a child process and checks signature invalidation
  and no-op on unchanged environment; existing compiler identity/dynamic
  wrapper tests still pass. No-op builds invoke 0 compilers/linkers and do
  not rewrite cache, toolchain cache or `compile_commands.json`.

### 4. TermLib rendering, allocation, input, virtualization, Unicode, idle CPU

- `src/termlib/input.lua`: parser rewritten around a byte cursor instead of
  per-character buffer slicing (plain 3 KB chunk 5663 -> 1709 us), shared
  empty result, split bracketed-paste marker preserved. Added regression
  tests for large chunks and split paste markers.
- `src/termlib/unicode.lua`: ASCII fast paths for `len`, `truncate`, `slice`,
  `sanitize`; default-policy width cache without string keys; cluster
  segmentation on parallel arrays without per-codepoint tables; bounded
  cache of cluster splits for repeated non-ASCII UI text (512 entries,
  strings > 2048 bytes bypass); `truncate` returns the original string when
  nothing is cut. Conformance (official GraphemeBreakTest) still passes.
- `src/termlib/screen.lua`: `Screen:print` non-ASCII path resolves SGR once
  and places clusters directly; `fill`/`hline`/`vline`/`box` write cells with
  pre-resolved SGR and clip intersection, preserving wide-cell invariants
  (tested).
- `src/termlib/widgets/list.lua`, `virtuallist.lua`: style lookup and marker
  padding hoisted out of the row loop; Unicode marker width alignment fixed
  for List; unchanged public behavior otherwise.
- `src/termlib/widgets/editor.lua`: full-line draw avoids re-concatenating
  cached clusters for non-wrapped viewports.
- Representative workloads added in `benchmarks/app_workloads.lua` (input
  bursts, ASCII/Unicode frames, 200k Unicode list, 1M styled VirtualList,
  100k Table, 5k-line Editor, realistic 120-frame headless app). Results are
  in `docs/PRODUCT_BUDGETS.md` and `docs/benchmarks.md`; key changes:
  fill+box 6.8x, Unicode list 2.6x, VirtualList 1.9x, Table 2.7x, plain input
  3.3x, realistic app 251 -> 210 ms. Micro full/diff render and editor
  insert stay within noise of the previous round.

### 5. Studio practical workflow and clipboard/PTY evaluation

- Clipboard copy (`Alt-C`, palette `copy`) copies selection or current line
  through TermLib's existing opt-in OSC 52 capability (`TERMLIB_OSC52=allow`,
  deny by default) and reports denial; paste remains bracketed paste. No new
  dependency.
- On quit, Studio kills and cleans an active build/run/git job (verified
  locally: no leftover process after Ctrl-Q during a running target).
- PTY terminal evaluated in `docs/studio.md`: pure Lua lacks `forkpty`/ioctl;
  external `script`/`socat` is not portable across GNU/BSD/BusyBox/Termux/Windows
  and would still require an ANSI emulator; decision is to keep the
  non-PTY output panel (progressive output, bounded memory, cancellation,
  diagnostics) and not add a heavy/native dependency. Interactive
  full-screen programs remain explicitly outside Studio.
- Existing project creation, build, run (default target from
  `inspect.default_run`), test, diagnostics, targets/graph/packages, LSP
  navigation and session persistence remain; help/docs updated.

### 6. Reference applications (TermLib + LuaMake + LuaNC reuse)

- Added `examples/reference/tasks/`: pure-Lua task store + library bundle +
  CLI + TermLib TUI + test target + file persistence + package/relocation
  with `TERMLIB_SRC` support; headless TUI smoke in `tests/reference_apps.py`.
- Documented and exercised the opt-in LuaNC backend without duplicating
  compiler/engine code: `examples/reference/tasks/README.md` and
  `examples/reference/greeter/README.md` use LuaMake's existing
  `--lua-backend=luanc --luanc=PATH` manifest pipeline; `tools/dist_native_check.sh`
  now runs the greeter reference through the installed `luanc-run` and the
  tasks CLI through the native LuaNC runtime in the existing `g10.yml`
  native-distribution job (CI evidence required; no heavy native build was
  run on the development host).
- `tests/reference_apps.py` verifies greeter and tasks build/run/test/
  package/relocate/TUI/CLI and runs optional `--luanc PATH` checks when a
  compiler is supplied (SKIP otherwise, never silently enabled).

### 7. Product-level performance budgets

- `docs/PRODUCT_BUDGETS.md` defines explicit budgets for LuaMake startup,
  no-op and incremental builds, TermLib rendering/memory/idle CPU, input and
  representative workloads, Studio startup/idle/RSS, and distribution
  size/member limits, with before/after tables and methodology.
- `tools/check_product_budgets.py` enforces 45 budgets (structural no-op
  invariants, workload ceilings, archive size/members/exclusions) and exits
  non-zero on violation. Run locally: 45 passed, 0 failed.
- `benchmarks/product_bench.py` now also verifies no-op rewrites of cache,
  toolchain cache and `compile_commands.json`, and collects the
  representative `benchmarks/app_workloads.lua` results. Budgets are
  regression guards, not Quality Lab acceptance.

### 8. Security boundaries and handoff

- `docs/SECURITY_BOUNDARIES.md` maps trust assumptions, sensitive product
  surfaces (distribution/installer manifest confinement, package/cache,
  process jobs, Studio execution/cancellation, OSC 52 policy, terminal
  sanitization, input parser, toolchain PATH scan, LuaNC experimental scope),
  evidence and known partials; it explicitly hands adversarial review to the
  dedicated Quality Lab security front and states no certification is
  claimed.
- Hardened `tools/dist.lua` (`safe_member`, manifest validation, upgrade
  orphan removal, verify rejects unsafe/duplicate/malformed entries) and
  `tools/native_install.c` (manifest member validation, uninstall validates
  the whole manifest before unlinking). `tests/dist_product.py` verifies a
  tampered manifest cannot delete or touch outside files.

## Round 3 — final stabilization and integration readiness

Candidate code commit: `7a86ef0` (on top of `133a110`; the docs/request and
`PRODUCT_PROVENANCE.md` commit is the docs head). Integration base remains
`79b4cc0`; compiler subtree diff vs `79b4cc0` is empty; DYNABI 6
(`luanc-dynamic-6`), runtime `e15efcb726b4e995`, header
`ce4f032c1d64eb6c` unchanged.

### Authoritative CI provenance correction

Authoritative GitHub Actions metadata (`Leonisaurov/TermLib`) resolves the
previous report's inconsistent matrix run ID:

| Run | Workflow / event | Commit | Result |
| --- | --- | --- | --- |
| `51659139693` | `matrix` / push | `133a110` | **success 10/10** (Lua 5.1–5.5, LuaJIT, Studio E2E, real terminals, ARM64 glibc, ARM64 Bionic) |
| `51659148941` | `G10 integration` / dispatch | `133a110` | **success 4/4** (native contract, distribution incl. product onboarding/reference/budgets, Studio repeat, native distribution incl. reference via `luanc-run`) |
| `51656624959` | `matrix` / push | `6e086ad` | failure: ARM64 glibc + ARM64 Bionic lock test (fixed in `133a110`, Lua process pid instead of parent pid); other 8 jobs success |
| `51656632680` | `G10 integration` / dispatch | `6e086ad` | **success 4/4** |

Artifacts for `51659148941`: `termlib-conventional-133a110...` id
`17797059340` (2,596,033 bytes,
`sha256:eadb900211410f68b667ac37a893c59b8287af3961e42c9dbd105aee81601e60`);
`termlib-native-133a110...` id `17798856075` (18,819,262 bytes,
`sha256:e2804dfd1cb9f7385ba4b7de5e4bf2271ba59cafcedfc2585084216cd437adc9`).
Final candidate archive sizes/hashes/counts and local validation results were
recorded in `PRODUCT_PROVENANCE.md` at the repository root. **Integration
correction:** the product-branch recorded TermLib hash `394355f6...` (420
files) was computed with two ignored generated
`examples/reference/*/compile_commands.json` files present; integration fix
`3e18505` excludes them and the corrected clean-tree hashes/sizes/counts are
in `PRODUCT_PROVENANCE.md` on the integration branch (excluded from the
archives).

### Implemented stabilization

- **Lua installer (`tools/dist_install.lua` + `tools/dist.lua`) is
  transactional and recoverable** without new dependencies: POSIX-rename
  staging/rollback journal (`moving_old`, `placing_new`, `committed`,
  `uninstall_moving`, `uninstall_committed`), atomic manifest write, crash
  recovery on next install/uninstall/`recover`, unmanaged-file backup/restore,
  upgrade orphan removal, prefix lock (`PREFIX/.luamake-install.lock`) and
  package lock (`build/dist/.package.lock`). `native-install`/`uninstall`
  use the same engine. `tools/dist.lua recover PREFIX` added.
- **Native C installer (`tools/native_install.c`)** gained the equivalent
  journaled crash recovery, manifest moved aside/restored, transactional
  uninstall, stale-owner prefix lock, and `recover PREFIX` command; manifest
  path confinement retained. Covered by `tests/native_install_check.py`
  (24 checks: install/upgrade/failed-upgrade rollback/unsafe manifest/all
  journal phases/concurrent installs/uninstall).
- **Studio lifecycle**: shared `terminate_job` kills (TERM+KILL), bounded
  waits and cleans build/run/git/global-search jobs; `tests/studio_process_e2e.py`
  verifies opt-in OSC 52 copy, palette `test` action and clean quit during an
  active 30 s target with no leftover process.
- **Tests**: `tests/test_dist_install.lua` (10 installer recovery/rollback
  tests, in the main suite), `tests/dist_product.py` (concurrent package and
  concurrent install coherence, transactional/no-temp checks, `recover`
  command), `tests/native_install_check.py` (added to g10 distribution CI),
  `tests/studio_process_e2e.py` (added to matrix Studio CI). Main suite now
  781 passed, 0 failed, 0 skipped; compiler suites unchanged 100 + 2;
  bounded soaks `tests/soak.lua 10` and `tests/soak_luamake.lua 10` pass with
  no orphan/process/temp/hard-leak regression.
- **CI hardening**: `.github/workflows/matrix.yml` now declares top-level
  `permissions: contents: read`; action SHA pinning and compiler/interop
  workflow permissions remain SEC-005 owner/handoff items.
- **Quality Lab coordination**: `docs/Q13_PRODUCT_VALIDATION_REQUEST.md`
  requests independent validation of packaging, manifest confinement,
  installer recovery/concurrency, process lifecycle, cache handling and
  product trust boundaries, explicitly preserving Q9/Q11/Q12 and stating
  SEC-007/SEC-008 remain open release blockers for standalone LuaNC Native
  Dynamic (`007d5f4`); Strict AOT and Native Dynamic stay rejected.
- **Integration readiness**: `integration/g10-luanc` is still `79b4cc0` and
  an ancestor of this branch (fast-forward/clean merge expected). The branch
  does not push to or rewrite other agents' branches. Integration owner steps
  and candidate validation evidence are recorded below.

### Round 3 verification (local)

```sh
lua5.4 tests/run.lua                              # 781 passed, 0 failed, 0 skipped
lua5.4 compiler/tests/run_tests.lua               # 100 passed, 0 failed
lua5.4 compiler/tests/run_multistate.lua          # 2 passed, 0 failed
python3 tests/dist_product.py                     # all checks pass
python3 tests/native_install_check.py             # 24/24 checks pass
python3 tests/studio_process_e2e.py               # 7/7 checks pass
python3 tests/reference_apps.py                   # 13 pass, LuaNC SKIP locally
python3 tools/check_product_budgets.py --repeat 2 # 45 budgets; rerun on quiet host/CI
lua5.4 tests/soak.lua 10                          # OK, heap growth 0.68 MB
lua5.4 tests/soak_luamake.lua 10                  # OK, all scenarios/no orphan
```

### Remaining blockers / limitations

- **SEC-007 (High) and SEC-008 (Medium)** remain CONFIRMED open for the
  standalone LuaNC direct-JIT candidate `007d5f4` per Q12/Security Lab; Native
  Dynamic is not security-accepted and Strict AOT/Native Dynamic remain
  rejected. Do not integrate the compiler candidate or treat green product
  CI as compiler acceptance. QA-003/035/036 and LuaNC `errors:46`/`gc:122`
  remain open from the respective reports.
- The integrated product candidate (`7a86ef0` + docs) does not modify
  compiler/runtime/ABI or Quality Lab files; Q9/Q11/Q12 evidence preserved.
- POSIX shell/GNU compatible tar/POSIX rename assumptions remain for LuaMake
  and distribution tooling; Windows is unsupported. Native C installer
  warnings/path truncation under pathological paths use fixed `MAX_PATH` as
  before; adversarial path-length review is part of the Q13 request.
- Independent Quality Lab validation Q13 is requested but not yet executed
  (external front); functional tests are not security certification.
- Studio still has no integrated PTY terminal; OSC 52 clipboard write is
  opt-in only. Shared host load can make single performance samples noisy;
  budgets are structural/ceiling regressions with headroom and CI repeat 2.

## Measurements (this round, local)

Full tables in `docs/PRODUCT_BUDGETS.md`. Baseline `2557f95`, Linux x86-64,
Lua 5.4, shared host:

- LuaMake 10-TU no-op median 34.1 -> **26.5 ms**; external execs per no-op
  16 -> **10** (5 shells); depfile parse 32.3 -> **7.8 ms**; single edit
  145 -> **131 ms**; header edit 273 -> **256 ms**; clean -j4 282 -> **267 ms**.
- TermLib representative: fill+box 2367 -> **345 us**; 200k Unicode list
  3430 -> **1312 us**; 1M styled VirtualList 1441 -> **752 us**; 100k Table
  1136 -> **416 us**; plain 3 KB input 5663 -> **1709 us**; mixed 5 KB input
  2854 -> **1326 us**; realistic headless app 251 -> **210 ms**.
- Studio: idle CPU 70 -> **50-60 ms / 2 s**; RSS 7520 -> **6992 KB**;
  startup within noise (~55 ms; cumulative from `79b4cc0` 74 -> 55 ms).
- Distribution: `termlib` 8.73 MB / 511 -> **~2.42 MB / 503** members;
  `luamake` **183 KB / 129** members; byte-identical across umasks.

## Verification commands (local, current tree)

```sh
lua5.4 tests/run.lua                                 # 771 passed, 0 failed, 0 skipped
lua5.4 compiler/tests/run_tests.lua                  # 100 passed, 0 failed
lua5.4 compiler/tests/run_multistate.lua             # 2 passed, 0 failed
python3 tests/studio_e2e.py                          # 19/19 checks pass
python3 tests/studio_love_e2e.py                     # 7/7 checks pass
python3 tests/pty_test.py                            # keyboard/mouse/resize/Studio search pass
python3 tests/dist_product.py                        # all checks pass (incl. upgrade/repair/manifest safety)
python3 tests/reference_apps.py                      # 13 checks pass; LuaNC SKIP without compiler
python3 tools/check_product_budgets.py --repeat 2    # 45 passed, 0 failed
python3 benchmarks/product_bench.py --repeat 3 --json
lua5.4 benchmarks/app_workloads.lua
cc -fsyntax-only -std=c99 tools/native_install.c     # C installer syntax check
```

Local Studio policy check (manual, not committed): with `TERMLIB_OSC52=allow`,
`Alt-C` emitted `ESC ]52;c;... BEL` and reported the copied byte count; during
a running 30 s target, `Ctrl-Q` exited Studio with no leftover process
matching the project path.

## Known limitations / not claimed

- LuaMake remains POSIX-shell based (`find`, `mkdir`, `stat`, `pwd`, `tar`,
  `setsid`, `sleep`); one `stat` shell probe per compiler per build remains on
  no-op builds (no compiler invocation). Windows is not supported.
- (Superseded in Round 3) both Lua and native C installers are now
  transactional/recoverable with journal recovery and prefix locks.
- (Superseded/updated in Round 3) Manifest path hardening, installer
  recovery/concurrency and the reference `luanc-run` check are covered by
  local tests and CI; see Round 3. LuaNC/LÖVE Native remain experimental/
  opt-in; Strict AOT/Native Dynamic remain rejected and Q12 SEC-007/SEC-008
  block standalone Native Dynamic; Q9/Q11/Q12 evidence is untouched.
- Studio has no integrated PTY terminal (evaluated in `docs/studio.md`); OSC
  52 copy is opt-in and there is no system clipboard read. LSP features need
  `lua-language-server`/`clangd` on PATH.
- Security functional tests are regression evidence only; independent
  adversarial review is requested in `docs/SECURITY_BOUNDARIES.md`.
- Shared host load affects absolute benchmark timings; ratios and the
  documented headroom are the primary signal.

## Integration handoff

1. Review/merge `feat/product-engineering` onto the current
   `integration/g10-luanc` (`79b4cc0` at time of writing; fast-forward or
   clean merge expected). Do not merge to `main`, tag or publish without
   explicit owner authorization.
2. No compiler/runtime/ABI changes: DYNABI 6 (`luanc-dynamic-6`), runtime
   `e15efcb726b4e995`, header `ce4f032c1d64eb6c`; Q9/Q11 pins/verdicts
   unchanged.
3. Existing matrix, Studio/LÖVE and `g10.yml` workflows apply. The
   `distribution` job now also runs `tests/dist_product.py`,
   `tests/reference_apps.py` and `tools/check_product_budgets.py`; the
   `native-distribution` job also runs the reference projects through
   `luanc-run` under the masked-interpreter contract.
4. Regenerate distribution archives after merge (source/doc bytes changed);
   `tests/dist_product.py` and the budget checker verify reproducible archives,
   sizes, manifest safety and install/upgrade/relocation/uninstall. Exact
   final candidate hashes/sizes/counts are in `PRODUCT_PROVENANCE.md`.
5. Request Quality Lab Q13 independent validation using
   `docs/Q13_PRODUCT_VALIDATION_REQUEST.md`; keep SEC-007/SEC-008 release-
   blocking status for Native Dynamic and preserve Q9/Q11/Q12 evidence.
6. Security review handoff: files and requested scope are listed in
   `docs/SECURITY_BOUNDARIES.md` and
   `docs/Q13_PRODUCT_VALIDATION_REQUEST.md` (transactional installer journal
   confinement/recovery, native C installer, locks, process temp/cleanup,
   Studio clipboard/cancellation, toolchain PATH scan/probe cache, input
   parser bounds). Preserve Q9/Q11/Q12 evidence; report findings separately,
   never claim certification from functional tests.
