# Testing

## Running the suite

```sh
lua tests/run.lua
lua5.4 tests/run.lua
build/interpreters/lua-5.1.5/src/lua tests/run.lua   # built locally
luajit tests/run.lua
lua bin/luamake test
python3 tests/pty_test.py
lua tests/stress_paths.lua 18                         # adversarial path campaign
lua corpus/runner.lua                                # differential vs real Xmake
```

The runner sets up `package.path` itself. On-disk fixtures are unique per
process, so interpreter runs can execute in parallel.

## Results

**289 tests, 0 failed** on each of: PUC Lua 5.1, 5.2, 5.3, 5.4, 5.5 and
LuaJIT. Three real-pty scenarios pass: keyboard activation + Ctrl-C restore,
mouse click, resize while running.

## Suites

Static `t.it` blocks per file (the render differential registers 40 cases in a
loop, so the executed total is higher than the block count):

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
| `test_widgets2` | 25 | tabs, tree, radio, slider, sparkline, select, dialog, tooltip, markdown, editor, explorer |
| `test_document` | 12 | lines/gap/piece backends, editor save/EOL/external change/search/replace |
| `test_engine` | 21 | constraints, grid, clipping, scroll view, split pane, layers, mouse capture, regions, capture phase |
| `test_reactive` | 13 | signals, computed, effects, batching, stores, widget bind/dispose |
| `test_process` | 8 | exit codes, output capture, polling, timeouts, cancellation, cwd, job manager |
| `test_app` | 9 | headless runs, focus, typing, mouse, Ctrl-C, timers, resize, paste |
| `test_luamake` | 16 | DSL, deps/cycles, rules, options/modes/OS conditionals, diagnostics, incremental, hooks, clean |
| `test_native` | 11 | real C builds, static/shared artifacts, depfiles, flags, spaces, errors, parallel scheduler |
| `test_package` | 14 | SHA-256 both primitive paths, semver, lockfile, offline, archive integrity, unsafe tar |

## Stress campaign (paths and concurrency)

`tests/stress_paths.lua` builds a C project repeatedly in directories with
spaces, single/double quotes, Unicode, `$HOME`, `;`, `&`, `#`, parentheses,
brackets and backslashes.

- 18 sequential iterations: 18 passed.
- 4 concurrent instances x 6 iterations: 24 passed.
- Failing cases would be preserved under `build/stress-failures/` with a log;
  none occurred in these runs.
- The campaign found a real bug: `normalize()` treated `\` as a path
  separator on POSIX, so a directory literally named `back\slash` was created
  at a different path than the file write. Fixed (backslash is a separator
  only on Windows).
- The intermittent "paths with spaces" failure recorded in the G3 notes was
  **not reproduced** in these campaigns; it stays documented instead of being
  declared fixed.

## Differential corpus

`corpus/runner.lua` builds the same `xmake.lua` with real Xmake 3.1.3 and
luamake. Current counts: basic subset 41/41 compatible (100%), advanced 5/6
(one recorded divergence), 5 external projects attempted with none building
under Xmake 3.1.3 (all recorded). Details, hashes and per-project causes are
in [xmake-reference.md](xmake-reference.md).

## Known gaps

- ARM64, Termux, macOS and Windows were not run.
- Remote HTTP packages were verified manually against a local
  `python3 -m http.server`, not real internet repositories.
- No differential test beyond the corpus above.
- No long soak/leak test beyond benchmark peak RSS and pty sessions.
- The editor still stores whole lines; the measured comparison of line array,
  gap buffer and piece table is in [benchmarks.md](benchmarks.md), and the
  indexed hybrid remains pending.
