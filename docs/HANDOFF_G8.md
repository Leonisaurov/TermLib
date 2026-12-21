# Handoff G8

Persistent state for generation 8. Updated after every verifiable unit of
work. This file is the source of truth for the relay; a continuation prompt
may be older than this file.

## Current state

- Start: `3cab35f` on `main`, clean tree. G7 final checkpoint
  `checkpoints/termlib-gen7-final.tar.gz` (258 files, source only), SHA-256
  `c4c353ca5a1afffdad11953577f3868de811e5052d4748141b4403654a9dfd3b`,
  verified at the start of G8 (`sha256sum -c` OK, 258 members).
- Checkpoint restored into an isolated directory
  (`~/Develop/.tmp/g8-restore`) and executed there: **455 passed, 0 failed,
  0 skipped**.
- Baseline reproduced on the real tree on the six interpreter families
  (PUC Lua 5.1.5, 5.2.4, 5.3.6, 5.4.9, 5.5.1 built under
  `build/interpreters/`, plus system LuaJIT): **455 passed, 0 failed,
  0 skipped** each.
- QEMU is prohibited on this host (user decision); cross-architecture work
  is CI-only.

## G8 milestones

| ID | Milestone | State |
| --- | --- | --- |
| G8-A | Recovery: HEAD, checkpoint, 455-test baseline, `HANDOFF_G8.md` | done |
| G8-L | Portable object-cache keys | in progress |
| G8-LR | Optional remote object cache | implemented: directory + HTTP transports, remote index, validated downloads, circuit breaker, metrics (`luamake/remote.lua`) |
| G8-B | Clang C++ modules backend | pending |
| G8-X | External corpus expansion to 30 projects | expanded probe done: 16 Xmake-buildable, 14 equivalent; 30 needs new authentic clones |
| G8-P | Package SDK and local demo repository | repository, author tools and 12-step demo done; final distribution packaging pending |
| G8-T | TermLib framework and components | async, DataGrid, VirtualList, lazy TreeView, Form, Dock, ContextMenu, Notifications, FilePicker, DiffView done; more as the apps need them |
| G8-D | Document engine extensions | in progress: word-aware wrap, code folding, bookmarks (persisted by Studio); multi-selection, column editing and incremental highlight pending |
| G8-R | Terminal matrix, protocols, accessibility | protocols + capability matrix done; accessibility matrix for the app consumers done (Studio partial, Notes uncovered); real tmux/kitty/foot checks in `tests/terminals.sh`, Termux/Bionic userland verified; physical device not attached |
| G8-I | Studio workspace and LSP hardening | in progress: asynchronous global search, fold/bookmark session persistence, E2E green in CI; more panels and configurable keys pending |
| G8-Apps | Two independent applications | DB Explorer done (independent run, README, 1k/100k/1M benchmark, stress, captures); Log Viewer done (data+UI tests, luamake build, independent PTY run, README, benchmark, captures) |
| G8-SDK | External extension examples | pending |
| G8-Port | Termux recovery and CI | Termux userland (Bionic) verified, GitHub Actions green on all jobs; physical device blocked (not attached); ARM64/Bionic CI only (QEMU never on this host) |
| G8-Bench | Benchmarks | pending |
| G8-Q | Soak and adversarial audits | continuous |
| G8-Dist | Independent distribution candidates | candidates built and verified; publishing and apps pending |

## Decisions

- Keep every G7 capability; G8 changes are small commits with the suite
  passing before each commit.
- A cache key may only drop information when the drop is proven not to
  change the compiled artifact's semantics (normalized paths with prefix
  maps, compiler identity by version+target instead of path). Portable mode
  is explicit; the conservative key stays the default.
- Integrity is not authenticity: the remote cache (when implemented) is
  untrusted input; artifacts are verified before use.

## Progress log

- G8-A: HEAD/tree/checkpoint verified; 455 tests reproduced on six
  interpreter families on the tree and in an isolated checkpoint restore.
- G8-L1: portable object-cache keys (`--objcache-portable`): root-relative
  path tokens for sources, headers, flags and environment values; compiler
  identity by family/name/target/version instead of path; `-ffile-prefix-map`
  for debug builds when the toolchain supports it. Six new tests in
  `tests/test_objcache.lua`: cross-checkout reuse, debug object bytes equal
  across checkouts, absolute `-I` normalization, header invalidation,
  wrapper-vs-compiler separation. CLI demonstration: second checkout reused
  the object (1 hit, 0 stores); a flag change and a header change produced
  0 hits. Suite: 461 passed on the six interpreter families.
- G8-Dist1: version 0.4.0 (TermLib and luamake), regenerated 51-module
  rockspec, `CHANGELOG.md`, `docs/tutorial.md`, `docs/stability.md`, and
  `tools/dist.lua` (reproducible source candidates, per-file SHA-256
  manifests, luamake prefix install/uninstall, tree verification). In
  isolated directories: TermLib archive 461 tests pass, rock installs/loads/
  removes, widget and theme extensions load and dispose; luamake archive
  installs (26 files), builds and runs a C project from an unrelated
  directory, and uninstalls to an empty prefix. Nothing published.
- G8-R1: `termlib.caps` (capability detection + protocol policy), ansi
  helpers for kitty keyboard/focus events/OSC 8/OSC 52, focus events and
  kitty `CSI u` parsing in the input parser, and App wiring (enable/disable,
  focus dispatch, policy-checked `copy`). 17 new tests (`tests/test_caps.lua`);
  suite 478 passed on six interpreter families. Real tmux 3.8 run of
  `examples/hello.lua` verified; kitty/foot are installed but cannot run
  without a display (recorded as untested, not claimed).
- G8-R2: the pending `tests/pty_test.py` change was consolidated. The
  ANSI-stripping fallback does not reconstruct the screen and did not even
  make the Studio scenario pass (`termlib` was still missing): the
  differential renderer interleaves cell updates from other rows. Replaced
  by a terminal screen model in the test (CUP/home/erase, SGR and modes
  ignored, wide and combining characters, OSC skipped) and a needle is
  accepted only when it was visible as contiguous text on one row. Negative
  checks: fragments on different rows are rejected; a word written cell by
  cell with cursor moves is accepted. All four PTY scenarios pass
  (`python3 tests/pty_test.py`). Commit `c39a1ae`.
- G8-Ckpt1: relay checkpoint `termlib-gen8-relay.tar.gz` (265 files, SHA-256
  `614974581f38cf40c1ffe207cf1686e22755ad0f7aa0c530ef2fdd6784a7513a`),
  restored into `~/Develop/.tmp/g8-restore-relay` and executed there:
  478 passed. The checkpoint archive itself is local-only (untracked).
- G8-T1: reusable components: `termlib.async` (background jobs with
  streaming output, bounded capture, process-group cancellation, timeouts,
  pool slots, timer-driven polling, dispose), DataGrid and VirtualList
  (source-backed virtualization: only visible rows/cells are requested),
  lazy TreeView children, Form (validation with visible error markers),
  Dock (four areas, show/hide/resize/focus without destroying pages),
  ContextMenu, Notifications, FilePicker (explorer filtering) and DiffView
  (bounded LCS, hunk navigation). Tabs gained `remove_tab(index, {keep=true})`.
  Tests: `test_async` (13) and `test_components` (29). Commit `b220899`.
- G8-Apps1: DB Explorer (`apps/dbexplorer`), an independent app using only
  `require("termlib")`: SQLite through the `sqlite3` CLI with exact value
  fidelity (quoted wire format), read-only enforced by SQLite itself,
  asynchronous jobs with generation cancellation, virtualized grid over the
  whole table with on-demand pages, filter/sort/pagination, SQL editor with
  confirmation for destructive statements, results/history/schema tabs, row
  inspector, exports and error reporting. Fixed a real pool bug found while
  wiring it (`Jobs:poll` dropped jobs started from completion callbacks).
  Tests: `tests/test_dbexplorer.lua` (18) and `tests/test_dbexplorer_app.lua`
  (14, headless UI). Commit `1629736`.
- G8-L2: bundle and force fixes found while running the app against an
  installed prefix: (1) a bundled TermLib did not answer
  `require("termlib.<name>")` for submodules, so an independent app failed on
  `require("termlib.util")`; the bundle now registers every module in
  `package.preload` after the entry loads; (2) `-F/--force` was parsed but
  ignored by the build planner; `up_to_date` now honors it. Both with
  regressions in `tests/test_luamake.lua`. Commit `8324012`.
- G8-Apps2 (Log Viewer, recovered from the relay): the uncommitted viewer
  was preserved (backup in `~/Develop/.tmp`) and completed. Real defects
  found and fixed, not just test expectations:
  (1) `M.new` called `self._build_ui()`/`self._bind_commands()` with a dot, so
  the app could not even be constructed; (2) `scanner.truncated` was a boolean
  field called as a method by both the app and the test (now
  `truncated_flag` + `Scanner:truncated()`); (3) `_consume` concatenated the
  carried partial line on every chunk (quadratic on a giant line) - rewritten
  to concatenate once per chunk, cap the retained partial at `MAX_LINE` while
  tracking `partial_len`, and keep checkpoints exact; (4) `line()` read whole
  lines with `read("*l")` - replaced by a bounded reader with pushback so a
  line of any length costs bounded memory and never desynchronizes the
  handle; (5) the line cache was bounded by entries only - now also by bytes
  (`CACHE_BYTES`); (6) a paused viewer never detected rotation/truncation -
  `tick` now always detects (budget 0 reads nothing) and a reset indexes one
  bounded chunk; (7) export mixed views if the filter changed mid-run - the
  scanner, file generation and total are captured and a reset cancels it;
  (8) `find_next` without an open file; (9) the styled-span path of
  `VirtualList` bypassed control-character sanitization. `sanitize` was
  consolidated into `unicode.sanitize` (public, stable API) and is used by
  VirtualList, DataGrid and the viewer (paths, messages, status). Tests:
  `tests/test_logviewer.lua` (15, data layer incl. giant lines, partial cap,
  cache budgets) and `tests/test_logviewer_app.lua` (14, headless UI:
  filter+level, highlight, match navigation, bookmarks, export consistency,
  follow/pause, rotation while paused, JSON Lines, control sequences, tiny
  terminal, dispose during export). Suite: 581 passed on Lua 5.4 and 5.5.
- G8-Apps3 (DB Explorer completion): `apps/dbexplorer/README.md` (install,
  controls, security model, fidelity table, measured scalability, limits);
  `benchmarks/dbexplorer_bench.lua` (real 1k/100k/1M-row databases, wall time
  around child processes) and `benchmarks/logviewer_bench.lua`;
  `tests/stress_dbexplorer.lua` (real app on a headless terminal: repeated
  page/sort/filter/query cycles, viewport-only cell requests asserted,
  runaway query cancelled in bounded time, reopen cycles, export verified
  line by line, Lua heap bounded) - 24 checks at 100k rows and 18 at 1M,
  0 failed. Authentic captures `docs/captures/dbexplorer.{frames,gif}` and
  start/end PNGs via `tools/scenarios/dbexplorer.lua`. Numbers are in
  `docs/benchmarks.md`; the Log Viewer's `_consume` no longer builds a
  per-line substring when levels are not tallied.
- G8-Apps2-independence: `luamake install PREFIX termlib` exposed a real
  packaging defect - install ignored the requested targets and copied a test
  target's working directory (with leftover `process-group-*` files) into the
  prefix. Fixed in `c2567db` (install builds/copies only the requested
  targets and never test/phony kinds; uninstall mirrors it) with a regression
  in `test_luamake`. Reinstalled: the prefix contains exactly
  `lib/termlib.lua`. The Log Viewer was copied outside the repository (no
  build outputs), given a 500-line log, and run in a real PTY
  (`script -qec` with `stty rows 30 cols 100`) with only
  `LUA_PATH=PREFIX/lib`: it rendered, indexed 100% (T/D/I/W/E tallies),
  followed, and quit cleanly through Ctrl-Q. A missing file is reported
  through the same path. Capture tooling (`tools/capture.lua`) now finds app
  packages; `tools/scenarios/logviewer.lua` drives the real viewer and
  produced `docs/captures/logviewer.frames`, `.gif` and start/end PNGs.
- G8-Apps1-independence: TermLib installed into an isolated prefix
  (`luamake install PREFIX termlib`), the DB Explorer copied outside the
  repository (no build outputs) and run in a real PTY with only
  `LUA_PATH=PREFIX/lib`: it opened a database outside the tree, browsed a
  table and quit. The development checkout was not reachable from that
  directory.

## Blocks

- Termux: no Lua interpreter on the device; `pkg install` blocked by a
  termux-nix lock from another session (not killed). See
  `docs/portability.md`.
- ARM64/Bionic: CI-only; QEMU never runs on this host.

## Round 2 state (this relay)

- Six-family matrix: PASS on 5.1/5.2/5.3/5.4/5.5 (615 each) and LuaJIT (617)
  at `028e693`; `docs/matrix.md` keeps the per-commit table.
- External corpus: 14/14 Xmake-buildable and 13/14 equivalent on the original
  set; the 28-project expansion probe found only 2 more Xmake-buildable
  projects here. `ctxco` now builds with luamake (`target_end` and language
  filtering), `ttp` needs `add_vectorexts`. Combined: 16 Xmake-buildable,
  14 equivalent, 30 not reachable without new authentic clones.
- Distribution candidates rebuilt and verified outside the tree; the
  rockspec lists 61 modules (`8c378ba`).
- Critic round 2 on the F1-F5 fixes: **APPROVE WITH CONDITIONS**. It re-ran
  every attack itself: F1 (four scenarios), F2 (170 rounds, 0 overlaps),
  F3 (gives up at the deadline), F4 (lock unchanged after a failed update),
  F5 (escape rejected, internal symlink accepted), and the 5.1/LuaJIT exit
  codes (21/21 each). One new confirmed finding (medium-low): `kill -0`
  returns EPERM for another user's live process, which made a live lock look
  stale; fixed in `1a630fb` by checking `/proc/<pid>` on Linux (fallback
  elsewhere) with a regression. The residual two-reclaimer race stays an
  open question, documented in `lock.lua`, not reproduced under stress.
- Closing six-family matrix: **619 passed** on 5.1/5.2/5.3/5.4/5.5 and
  LuaJIT at `1a630fb` (the last code commit).
- Checkpoint `termlib-gen8-consolidated.tar.gz` regenerated at that state:
  332 files, SHA-256 `16fed271b079b2f946a28e6d8db43ed6396914281ce6c9c5effab4f36f1f68c0`,
  restored into an isolated directory and executed there: 619 passed.

## Next concrete action

P1 fronts: re-run the external corpus (14 projects) on the current tree and
try `xmake-template` with the Clang modules backend, then Studio/document
extensions, the accessibility matrix and the G7-vs-G8 benchmark comparison.
The package repository (`examples/repository/demo.lua`, 12/12) and the Clang
modules backend are consolidated.

## Clang C++ modules backend (consolidated)

- `modules_probe` now selects a backend by real compiles: GCC (`-fmodules-ts`
  syntax check) or Clang (`--precompile` to a PCM, then a consumer compiled
  with `-fmodule-file=`). The executable name is never trusted; Clang 23.1.7
  and GCC 16.2.1 both pass on this host.
- Clang pipeline: one PCM per interface unit in topological order, an object
  compiled from the PCM, and the transitive `-fmodule-file` closure
  (partitions included) for every importer and implementation unit. The GCC
  path is unchanged.
- Interface units (`export module`) are now distinguished from implementation
  units (`module foo;`): the old scanner treated both as interfaces and would
  have rejected a normal interface + implementation pair.
- Incremental: a no-op rebuild does nothing; an interface change invalidates
  every C++ unit through the module-hash signature; a PCM corrupted on disk is
  detected by its stored digest and rebuilt; debug/release are independent.
- Real regressions in `tests/test_modules.lua` (6 blocks, skipped honestly when
  the installed compiler lacks the backend): build/no-op/invalidation for both
  backends, partitions + implementation units + transitive imports, corrupted
  PCM, configurations, circular import diagnostic.
- Still open: PCM export across dependency targets, header units, and the
  `xmake-template` corpus project (blocked by a git package that itself
  builds with Xmake).

## Studio front (partial)

- Persistent settings and session restore (`studio/settings.lua`, wired in
  `studio/app.lua`): stored per project in `.luamake/studio.lua` (or
  `$STUDIO_SETTINGS`), restoring open files, active tab, cursor positions and
  theme on start and saving them on exit. The file is loaded with an empty
  environment and only well-typed known fields are accepted: a corrupted or
  hostile file is an empty configuration, never executed code. Saves are
  atomic (temp + rename). 6 regression blocks in `test_studio`.
- `tests/studio_e2e.py` was re-run after the change: it passed on the second
  run (the first run flaked on the final Ctrl-Q stage under the concurrent
  corpus load; recorded as intermittent, not declared fixed).
- Still open: dock panels, plugin management UI, symbol navigation,
  configurable keybindings, formatters/analyzers.

## Accessibility front (partial)

- `tui.theme.high_contrast()`: every role covered, focus/selection states carry
  underline or reverse video (never color alone).
- `tests/test_accessibility.lua` (6 blocks): Tab/Shift-Tab focus cycles of the
  real DB Explorer and Log Viewer trees, visible-focus proof from the rendered
  SGR, keyboard-only filtering, non-color markers, tiny terminals (down to
  20x5) and the high-contrast theme.
- `docs/accessibility.md` records the matrix honestly: Studio is PARTIAL
  (PTY E2E only), Notes is not covered, kitty/foot remain untested without a
  display and screen readers are not validated.

## Package audit round 1 (critic, mode B): RECHAZAR -> fixed

The critic rejected the "consolidated" claim with five confirmed findings,
each now fixed with a regression:

- F1 (medium): an optional requirement marked its package name optional for
  ever, so a later hard dependency on the same name was dropped silently.
  Optional is now per requirement and a branch resolved as "optional missing"
  is retried once a hard requirement appears (`test_package`).
- F2 (medium): stale-lock reclaim had a TOCTOU that could give two holders.
  Reclamation now runs under a `.reclaim` lock and removes+takes the stale
  lock in one critical section. The critic's own harness
  (`~/Develop/.tmp/lockrace/run.sh`, 6 processes, stale lock per round) went
  from 12/80 overlapping rounds to **0/80**.
- F3 (medium-low): the reclaim branch ignored the deadline (infinite loop).
  The deadline is now checked on every iteration (`test_luamake`).
- F4 (low): `pkg update` deleted the lockfile before resolving. It now
  resolves with `ignore_lock = true` and the lockfile is only rewritten by a
  successful resolve (`test_package` asserts a failed update keeps it).
- F5 (low-medium): the symlink guard compared string prefixes, so a sibling
  `pkg-evil` next to `pkg` was accepted. It now compares path boundaries
  (`test_package`).
- F6 (uncertain): the lockfile's stored sha256 is not used when reusing the
  lock; left open and documented.

The six-family matrix also found a real portability defect: on Lua 5.1 and
LuaJIT `io.popen():close()` returns true even when the command failed, so DB
Explorer's synchronous executor reported success for failed SQLite commands
(read-only tests failed there). The executor now appends an exit-code marker
and reads it back, which works on all supported Lua versions.

## Repository front (consolidated)

- `examples/repository/demo.lua` assembles a repository in
  `build/repository-demo`, serves it over a local HTTP server and drives the
  real CLI through 12 asserted steps: publication, download (with an
  interrupted `.part` transfer), integrity (a tampered archive is rejected and
  leaves no package), transitive resolution, installation (framework, both
  apps, native C library, luamake extension, two concurrent clients on one
  shared cache), lockfile reuse, update, controlled downgrade, optional
  dependencies, version conflicts, offline reinstall, uninstall isolation.
  All 12 pass.
- Packages: acme.color 1.0/1.1/2.0, acme.solar 1.0/1.1, acme.gauge,
  acme.plugin, acme.rule (luamake extension), acme.archive (tar.gz through
  index.lua), acme.native (C library built by luamake during install), plus
  termlib 0.4.0, dbexplorer 0.1.0 and logviewer 0.1.0 generated from the tree.
- Author tools: `tools/validate.lua`, `tools/deps.lua` (real resolver, no
  install) and `tools/pack.lua` (deterministic archives + SHA-256 index).
- Defects found and fixed while wiring it: absolute module directories were
  re-rooted under the project; module files returning a table were ignored;
  `target:add("defines", ...)` (real Xmake API) was unsupported; acme.solar
  1.0.0 accepted acme.color 2.0 despite using the 1.x API; the resolver's
  conflict message never named the package whose constraints were impossible.
- Security model documented in `examples/repository/README.md`: SHA-256 is
  integrity, not authenticity; no signature exists; recipes are trusted code.

## G8-Final (relay 2026-12-19)

The remote repository's first GitHub Actions run
([50453103233](https://github.com/Leonisaurov/TermLib/actions/runs/50453103233),
push of `5e7f566`) exposed failures that the local environment never showed.
They were diagnosed from the CI logs, fixed with regressions, and the
per-job causes live in `docs/matrix.md`:

| Front | Root cause | Fix |
| --- | --- | --- |
| C++ modules (P0.1) | GCC importers had no dependency on their interface tasks, so `jobs=2` compiled them before `gcm.cache/<module>.gcm` existed; a stale local `gcm.cache` masked it | importers depend on the transitive interface closure; the BMI is an output with a digest; the probe compiles interface + consumer; regression with a heavy interface |
| Studio E2E (P0.2) | `build/` does not exist in a clean checkout; a developer-specific temp path was assumed | directory created, system tmp dir, no checkout assumptions |
| Intermittent Ctrl-Q exit (P0.2) | the global search walked the whole project synchronously in the event loop: quitting waited 1.4-8.6 s and hung >20 s under strace | find as a job + scanning in timer slices; quit latency 0.01 s; PTY harness asserts < 5 s |
| Editor soak (P0.3) | the harness kept one table per sample (~1 MB of the measured heap) | scalars + one number per sample, streamed CSV; 60 s on 5.2 plateaus at 1.45 MB |
| Lua 5.5 (P0.4) | `leafo/gh-actions-lua@v11` has no 5.5 build (404) | official tarball built in CI with SHA-256 verified (`1c4b4068...73dce`) |
| ARM64 (P0.5) | the image lacked g++, curl, sqlite3 | installed; the Bionic job runs the full suite in `termux/termux-docker:aarch64` under QEMU in CI |

Real Bionic validation was done in a Termux userland (`termux/termux-docker`,
natively x86_64 on this host - no emulation, QEMU stays CI-only). It went
from 8 failures to a green suite and drove general fixes, not project-name
exceptions:

- generated Lua launchers used `#!/bin/sh`; Android has `/system/bin/sh`
  (the shebang now follows the build host);
- SQLite 3.55 prints strings with control characters as `unistr('...')` in
  `-quote` mode; the DB Explorer parser decodes the escapes;
- Termux ships `g++` as a link to Clang, so the modules test must assert the
  BMI of the real backend (and the probe must prove a real BMI round trip);
- test wrappers and lock tests assumed `/bin/sh`, a reaping init and non-root;
- the parallel-scheduler test now calibrates against the host's spawn cost
  instead of a fixed wall-clock bound.

Final Termux result on the verified tree: **620 passed, 0 failed, 3 skipped**
(`rustc` absent; GCC modules backend absent because there is no GCC).

TermLib framework work in the same relay (G8-D):

- word-aware line wrapping (breaks after whitespace, hard-breaks only a word
  wider than the editor);
- code folding (`fold`, `unfold`, `toggle_fold`, `fold_containing`,
  `folded_lines`, `clear_folds`) with gutter marker, wrap-aware rendering and
  navigation that skips folded blocks;
- bookmarks (`toggle_bookmark`, `bookmark_lines`, `goto_bookmark`,
  `clear_bookmarks`);
- Studio: F11 toggles folds, Ctrl-B toggles a bookmark, Ctrl-N /
  Ctrl-Shift-N navigate them, and folds + bookmarks persist per file in the
  project session (validated on load).

Still open (unchanged): remote object cache (G8-LR), 30-project corpus (needs
new authentic clones), Studio LSP hardening and the remaining Studio panels,
real kitty/foot/tmux captures, the physical Termux device, benchmarks re-runs,
and the final distribution.

### CI after the P0 fixes (G8-Final)

Run [50459188753](https://github.com/Leonisaurov/TermLib/actions/runs/50459188753)
on the pushed P0 commits: **8 of 9 jobs green** - Lua 5.1, 5.2, 5.3, 5.4,
5.5 and LuaJIT, ARM64 glibc under QEMU and the real Termux/Bionic ARM64 job.
The only red job was Studio E2E: completion and diagnostics need a language
server (clangd is now installed in that job) and the broken-build check raced
the asynchronous build (the E2E stages now wait for the app's own output
instead of fixed delays; the overall timeout is only a hang cap).

A separate exit observation is documented in `docs/matrix.md`: after the
blocking-search fix the process always restores the terminal and completes
every traced step, but this sandboxed host occasionally keeps it from exiting
for 90 s (state R, empty address space). CI's Studio job did exit cleanly; no
cause is claimed.

Corpus probe (stopped early to keep the host free): 9 new authentic projects
tried, 2 build with the reference Xmake (`AmelieHeinrich/Termina`,
`AmethystAPI/Better-Inventory`), 7 fail; results in
`build/corpus/probe8/results.tsv` with per-project Xmake logs. Continuing the
probe and running the luamake differential on the new buildable ones is the
next corpus step.

### G8-Final continued (same relay)

- **G8-LR remote object cache: implemented** (`luamake/remote.lua`, wired in
  `objcache.lua`, `build.lua`, `cli.lua`; docs in `luamake.md`). Directory and
  HTTP (curl GET/PUT) transports, immutable envelopes keyed by the exact
  identity, an index per approximate key, validated downloads (identity,
  sizes, rolling hash, SHA-256) before anything enters the local cache,
  counted non-fatal failures, offline/read-only/timeout/size-limit options
  and transfer metrics. Tests: `tests/test_remote_cache.lua` (7, including a
  real HTTP round trip against a local PUT server) plus a build integration
  in `test_objcache` where a second cache root reuses objects through the
  remote. No authentication: integrity, not authenticity.
- **G8-D**: word-aware wrapping, code folding and bookmarks in the editor
  (`docs/api.md`), persisted per file by Studio with F11 / Ctrl-B / Ctrl-N.
- **G8-Q**: fuzz campaign 60 seeds x 800 operations: 0 failures; luamake
  soak 60 s: every scenario passed, heap growth 30 KB.
- **G8-Port/CI**: run 50459188753 was green on 8 of 9 jobs (all six Lua
  families, ARM64 glibc, real Termux/Bionic ARM64); the Studio E2E job was
  fixed afterwards (clangd installed, output-synchronized stages) and awaits
  the next run.
- **Corpus**: probe stopped early to keep the host free; of 9 new authentic
  projects, 2 build with the reference Xmake (Termina, Better-Inventory).
  Continuing the probe and the luamake differential for the new ones is the
  next corpus step; `build/corpus/probe8/results.tsv` has the data.

### Closing state of this relay

- Suite on the tree and on a restored checkpoint, Lua 5.5.1: **635 passed,
  0 failed, 0 skipped** (each of the other five families is CI's job).
- Checkpoint `termlib-g8-final.tar.gz`: 334 files, SHA-256
  `55b8748280fd84649d9a7443828c2d4aea283ca9255d437dc56f097f60b69397`,
  restored into `~/Develop/.tmp/g8-final-verify` and executed there: 635
  passed. Manifest and checksum tracked in `checkpoints/`.
- HEAD at the time of writing: `59dc856` (pushed). CI runs are tracked by id
  in `docs/matrix.md`; the Studio E2E job is the only one that was still red
  before its fix.

### CI runs of this relay

| Run | Commit | Result |
| --- | --- | --- |
| [50453103233](https://github.com/Leonisaurov/TermLib/actions/runs/50453103233) | `5e7f566` | first run: many failures, all diagnosed (see `matrix.md`) |
| 50459188753 | `c55599e` | 8/9 green; Studio E2E red (missing language server, build race) |
| 50463032859 | `59dc856` | 8/9 green; ARM64 glibc green again; Studio E2E red only on the completion dialog (lua-language-server was not installed yet) |
| next | `232a9f6` | installs lua-language-server and clangd; watches the final tree |

**Run 50464146581 at `232a9f6`: all nine jobs green** - the first fully green
CI run (six Lua families, ARM64 glibc, Termux/Bionic ARM64, Studio E2E).

**Run 50468690267 at `c3b53eb`: all ten jobs green**, including the real
terminal job (tmux headless, kitty under its own Xvfb, foot through Weston on
that Xvfb). The tracked checkpoint `termlib-g8-final.tar.gz`
(`37cf91619abc3f37cf8944a93a8cefb2c3166ca7c20cc9f57b9482f07862381a`, 335
files, 635 tests restored and executed) was taken at `c3b53eb`; this closing
note is the only later commit, and git history is authoritative.
