# Testing

## Product workflow checks

```sh
python3 tests/dist_product.py          # reproducible archives, upgrade/repair/relocation, concurrency, manifest safety, size budgets
python3 tests/native_install_check.py  # C installer recovery/journal/concurrency checks (24 checks)
python3 tests/reference_apps.py        # greeter + tasks reference projects; optional --luanc PATH
python3 tests/studio_process_e2e.py    # Studio clipboard, palette test, quit-while-running cleanup
python3 tools/check_product_budgets.py --repeat 2   # product performance/size budgets
python3 benchmarks/product_bench.py --repeat 3 --json
lua5.4 benchmarks/app_workloads.lua    # representative application workloads
python3 tests/studio_e2e.py            # PTY IDE flow (build/run/diagnostics/LSP/Git)
python3 tests/studio_love_e2e.py       # PTY LOVE Native palette lifecycle
lua5.4 bin/luamake -P examples/reference/greeter build
lua5.4 bin/luamake -P examples/reference/greeter test
lua5.4 bin/luamake -P examples/reference/tasks test
```

`tests/dist_product.py` verifies deterministic archives across umasks,
normalized tar metadata, manifest verification, archives excluding nested
`build/`/cache/bytecode, installation into a prefix with spaces,
init/build/run/test/package/relocation, upgrade/orphan/user-file handling,
tampered-manifest rejection and uninstall/reinstall. It is wired into the
`g10.yml` distribution job together with `tests/reference_apps.py` and the
product budget checker. `tools/check_product_budgets.py` enforces the
explicit budgets in [PRODUCT_BUDGETS.md](PRODUCT_BUDGETS.md).

## Running the suite

```sh
lua tests/run.lua
lua5.4 tests/run.lua
build/interpreters/lua-5.1.5/src/lua tests/run.lua   # built locally
luajit tests/run.lua
lua tests/luanc_contract.lua                        # LuaNC runtime contract (CLI end to end)
lua bin/luamake test
python3 tests/pty_test.py
python3 tests/studio_e2e.py                           # Studio end-to-end in a real PTY
python3 tests/studio_love_e2e.py                      # Studio LOVE Native palette lifecycle (stub SDK)
lua examples/repository/demo.lua                      # package repository, 12 asserted steps
lua tests/stress_paths.lua 18                         # adversarial path campaign
lua tests/stress_dbexplorer.lua 100000 6              # DB Explorer stress (rows, cycles)
lua benchmarks/dbexplorer_bench.lua                  # SQLite 1k/100k/1M scalability
lua benchmarks/logviewer_bench.lua                   # log indexing/scanning at 1M/5M
lua tests/fuzz_document.lua 25 500                    # reproducible document fuzz campaign
lua tests/soak.lua 60                                 # Editor memory/latency soak
lua tests/soak_luamake.lua 60                         # build-engine soak campaign
lua corpus/runner.lua                                # differential vs real Xmake
lua corpus/external_runner.lua                       # 14 authentic external projects
lua tools/termux-check.lua                           # Android/Termux environment probe
```

ARM64 under QEMU (see [portability.md](portability.md)):

```sh
PATH=$PWD/build/toolchains/arm64/root/usr/bin:$PATH \
LUA=$PWD/build/arm64/bin/lua \
build/arm64/bin/lua tests/run.lua
```

The runner sets up `package.path` itself. On-disk fixtures are unique per
process, so interpreter runs can execute in parallel.

## Results

**687 tests, 0 failed, 0 skipped** on Lua 5.4.9 at the G9 candidate. The
six-family matrix was run on PUC Lua 5.1.5, 5.2.4, 5.3.6, 5.4.9, 5.5.1 and
LuaJIT: 686/686 green on every family before the last regression block was
added, and the final CI matrix runs the 687-test tree on all six. The
`luanc_contract` end-to-end checks pass separately (22/22). The Studio PTY
end-to-end flow passes all its checks (`tests/studio_e2e.py`) and the four
real-pty scenarios pass (`tests/pty_test.py`): keyboard activation + Ctrl-C
restore, mouse click, resize while running, and Studio global search + quit.

Cross-architecture runs are CI-only: the user decided QEMU is not executed
on this host, so ARM64 Linux/glibc and Android/Bionic are prepared in
`.github/workflows/matrix.yml` and are **not executed** here. Termux on the
real device was not revalidated at this candidate (no Lua interpreter on the
device; see [pending.md](pending.md)).

## Suites

Static `t.it` blocks per file (`grep -c "t.it(" tests/test_*.lua` = 630);
the executed total is 687 because the render differential registers 40
cases in a loop and the Unicode conformance block runs 1187 official cases
inside two blocks (older 267/328 figures belong to earlier generations):

| Suite | Blocks | Covers |
| --- | ---: | --- |
| `test_utf8` | 13 | codec, invalid/overlong/surrogate input, iteration, slicing |
| `test_wcwidth` | 8 | codepoint widths, truncation, fitting, column slicing |
| `test_unicode` | 16 | clusters, width policies, cluster-safe truncation |
| `test_unicode_conformance` | 2 | pinned version + official GraphemeBreakTest (1187 cases) |
| `test_text_concepts` | 12 | bytes vs codepoints vs clusters vs columns, VS15/VS16, Indic conjuncts, wide graphemes |
| `test_style` | 9 | style specs, colors, ordering, merging |
| `test_screen` | 13 | cells, wide chars, half overwrites, clipping, boxes, diffs, cursor |
| `test_render_regions` | 2 (+40 loop) | terminal-model application of escapes; regional vs full diff on reproducible random screens |
| `test_input` | 17 | keys, modifiers, navigation, alt, split sequences, mouse, wheel, paste |
| `test_widgets` | 19 | box layout, focus, button, input, list, menu, checkbox, table, progress |
| `test_widgets2` | 29 | tabs, tree, radio, slider, sparkline, select, dialog, tooltip, markdown, editor, explorer |
| `test_document` | 22 | lines/gap/piece backends, editor save/EOL/external change/search/replace, indexed transactions |
| `test_engine` | 21 | constraints, grid, clipping, scroll view, split pane, layers, mouse capture, regions, capture phase |
| `test_reactive` | 19 | signals, computed, effects, batching, stores, widget bind/dispose, owned resources |
| `test_process` | 12 | exit codes, output capture and bounds, polling, timeouts, group cancellation, partial status, pid identity, cwd, job manager |
| `test_app` | 10 | headless runs, focus, typing, mouse, Ctrl-C, timers, resize, paste |
| `test_luamake` | 36 | DSL, deps/cycles, rules, options/modes/OS conditionals, diagnostics, incremental, hooks, clean, remove_files scoping, extension manifests |
| `test_native` | 25 | real C builds, static/shared artifacts, depfiles, flags, spaces, errors, parallel scheduler, external extensions |
| `test_objcache` | 28 | object cache identity, roundtrip, corruption, forged hashes, concurrency, budget, build integration |
| `test_plugin` | 16 | extension registry: versions, dependencies, lifecycle, dispose |
| `test_package` | 22 | SHA-256 both primitive paths, semver, lockfile, offline, archive integrity, unsafe tar |
| `test_dbexplorer` | 21 | wire format, quoting, pages, exports, read-only enforcement, script classification |
| `test_dbexplorer_app` | 17 | headless UI: objects, pages, filters, SQL, read-only, dialogs, count reuse, sanitize |
| `test_logviewer` | 15 | sparse index, on-demand lines, giant lines, cache budgets, rotation, levels, JSON, bounded scan |
| `test_logviewer_app` | 14 | headless UI: filter+level, highlight, navigation, bookmarks, export, follow/pause, control sequences |
| `test_modules` | 6 | real C++ modules: GCC and Clang backends, incremental no-op, interface invalidation, partitions, corrupted PCM, configurations, circular imports |
| `test_accessibility` | 6 | focus cycles (Tab/Shift-Tab), visible focus from rendered SGR, keyboard-only filter, non-color markers, high contrast, tiny terminals |
| `test_evaluator` | 5 | data chunks cannot reach a library, scripts keep their sandbox, syntax checks do not run a file |
| `test_remote_cache` | 16 | authenticated remote cache, constant-time tag comparison, credential redaction, forged/corrupt entries, isolation |
| `test_corpus` | 9 | corpus harness path resolution and outcome classification |
| `test_sdk` | 13 | package recipe SDK: manifest, dependencies, install helpers |
| `test_studio` | 17 | settings, session restore, keybindings, panel layout, buffer recovery |

`tests/luanc_contract.lua` is not in the list above: it drives the CLI in
subprocesses (22 checks) and is run on its own.

## Stress campaign (paths and concurrency)

`tests/stress_paths.lua` builds a C project repeatedly in directories with
spaces, single/double quotes, Unicode, `$HOME`, `;`, `&`, `#`, parentheses,
brackets and backslashes.

Generation-5 runs on the recovered tree:

- 18 sequential iterations: 18 passed.
- 4 concurrent instances x 6 iterations: 24 passed.
- Failing cases would be preserved under `build/stress-failures/` with a log;
  none occurred in these runs.
- The campaign found a real bug in generation 4: `normalize()` treated `\`
  as a path separator on POSIX, so a directory literally named `back\slash`
  was created at a different path than the file write. Fixed (backslash is a
  separator only on Windows).
- The intermittent "paths with spaces" failure recorded in the G3 notes was
  **not reproduced** in these campaigns; it stays documented instead of being
  declared fixed.

## Process engine regression

The generations-old intermittent failure (a successful command reported as
`-1`) was diagnosed as a race on the status file. The wrapper now publishes
it with an atomic rename and `process.parse_status` rejects empty/partial
content; `/proc/<pid>/stat` gives the real pid identity and process group,
so cancellation signals the group only when the job is its leader. The
regression tests cover partial status content and deterministic descendant
cancellation (the descendant is confirmed to exist before cancelling, three
rounds). See [process.md](process.md).

## Differential corpus (self-authored)

`corpus/runner.lua` builds the same `xmake.lua` with real Xmake 3.1.3 and
luamake. Current counts: basic subset 41/41 compatible (100%), advanced 5/6
(one recorded divergence), legacy external set 0/5 (none of those projects
builds under Xmake 3.1.3 here). Details, hashes and per-project causes are in
[xmake-reference.md](xmake-reference.md).

## External corpus (authentic projects)

`corpus/external_runner.lua`: 14 pinned upstream projects, all 14 build with
real Xmake 3.1.3 here, 13 build with luamake without modifying their build
files. This percentage is kept separate from the self-authored corpus. Full
table in [external-projects.md](external-projects.md).

## Known gaps

- Android/Termux, macOS and Windows were not run. ARM64 was run under QEMU
  emulation only, not on hardware.
- Remote HTTP packages were verified against a local
  `python3 -m http.server`, not real internet repositories.
- No differential test beyond the corpus above.
- The long campaigns are bounded soaks, not hours-long ones:
  `tests/soak.lua` (editor memory/latency) and `tests/soak_luamake.lua`
  (build engine) run for a given number of seconds, and the editor memory
  growth attribution is documented in [pending.md](pending.md).
- The editor stores its text in `document.indexed()` (persistent treap with
  4 KiB pieces and a lazy line index); the measured comparison of line array,
  gap buffer and piece table is in [benchmarks.md](benchmarks.md).


## Product-engineering regressions

Targeted tests added across the product-engineering rounds: `luamake init`
templates, generic reproducible packaging, changed-only file writes,
toolchain/no-op cache behavior, `inspect`/`list`/`graph` JSON,
`default_run` selection, Studio conventional default run target,
Unicode/ASCII fast paths, Screen cell reuse/fill/box/hline rendering,
linear input parsing and split paste markers, shared process temp cleanup,
environment-change (`CPATH`) invalidation, and cache hash/digest agreement
with the original algorithms. Run `lua5.4 tests/run.lua` (781 passed, 0
failed, 0 skipped) and the compiler suites (100 passed and 2 multistate
passed). The Studio PTY flows (including `studio_process_e2e.py` clipboard,
test action and quit-cleanup), distribution smoke, native installer check,
reference apps and budget checker are part of the mandatory CI jobs; the
matrix runs Lua 5.1–5.5, LuaJIT, real terminals, ARM64 glibc/Bionic and
Studio E2E. Transactional installer/journal tests are in
`tests/test_dist_install.lua` (included in the Lua suite).


## Product stabilization round (final integration readiness)

Additional coverage: `tests/test_dist_install.lua` (10 tests for staging
failure, simulated crashes in staging/moving_old/placing_new/committed/
uninstall_moving/uninstall_committed, automatic rollback on a real
filesystem failure, unsafe manifest, unmanaged-file restoration),
`tests/native_install_check.py` (24 checks including C installer journal
recovery, failed-upgrade rollback, unsafe manifest, concurrent installs and
uninstall), `tests/studio_process_e2e.py` (7 checks: OSC 52 copy, palette
`test`, quit during active long-running target with no leftover process).
Bounded soaks (`tests/soak.lua 10`, `tests/soak_luamake.lua 10`) pass with no
heap or orphan regressions. The 45 product budgets remain enforced by
`tools/check_product_budgets.py`.

## Integration packaging regression

`tests/dist_product.py` also writes a temporary ignored
`examples/reference/greeter/compile_commands.json` before packaging and
asserts the archive excludes generated `compile_commands.json` basenames.
`tools/check_product_budgets.py` excludes `compile_commands.json` from the
clean-archive budget check, and `g10.yml` asserts the uploaded archive
`SHA256SUMS` stay identical after reference-app and budget steps. These
checks back integration fix `3e18505`; the clean integrated candidate's
exact archive hashes/sizes/counts are in `PRODUCT_PROVENANCE.md` (excluded
from the archives). Q13 independent validation covers the full scope in
`Q13_PRODUCT_VALIDATION_REQUEST.md`; functional tests are not acceptance.
