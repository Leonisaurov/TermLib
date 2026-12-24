# Product engineering handoff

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
- The Lua source installer (`tools/dist.lua install`) copies in place rather
  than transactional staging; a failed copy is repaired by re-running install.
  The native C installer is transactional and now validates manifest paths.
- Manifest path hardening in `tools/native_install.c` and the new reference
  check through `luanc-run` are covered by local syntax/fixtures and need the
  existing CI `native-distribution` job (dispatched on this branch); no heavy
  native build was run on the development host.
- LuaNC/LÖVE Native remain experimental/opt-in; strict AOT/Native Dynamic
  remain RECHAZAR from Q9/Q11; Android/device and LÖVE Android remain other
  fronts. Q9/Q11 evidence is untouched.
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
   sizes, manifest safety and install/upgrade/relocation/uninstall.
5. Security review handoff: files and requested scope are listed in
   `docs/SECURITY_BOUNDARIES.md` (distribution/installer manifest validation,
   process temp/cleanup changes, Studio clipboard/cancellation, toolchain PATH
   scan/probe cache, input parser bounds). Preserve Q9/Q11 evidence; report
   findings separately, never claim certification from functional tests.
