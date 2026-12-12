# Testing

## Running the suite

```sh
lua tests/run.lua
lua5.4 tests/run.lua
build/interpreters/lua-5.1.5/src/lua tests/run.lua   # built locally
luajit tests/run.lua
lua bin/luamake test
python3 tests/pty_test.py
```

The runner sets up `package.path` itself. On-disk fixtures are unique per
process, so interpreter runs can execute in parallel.

## Results

**267 tests, 0 failed** on each of: PUC Lua 5.1, 5.2, 5.3, 5.4, 5.5 and
LuaJIT. Three real-pty scenarios pass: keyboard activation + Ctrl-C restore,
mouse click, resize while running.

## Suites

Static `t.it` blocks per file (the render differential registers 40 cases in a
loop, hence 228 blocks but 267 executions):

| Suite | Blocks | Covers |
| --- | ---: | --- |
| `test_utf8` | 13 | codec, invalid/overlong/surrogate input, iteration, slicing |
| `test_wcwidth` | 8 | codepoint widths, truncation, fitting, column slicing |
| `test_unicode` | 16 | clusters (combining, CRLF, Hangul, modifiers, ZWJ, flags), width policies, cluster-safe truncation |
| `test_unicode_conformance` | 2 | pinned version + official GraphemeBreakTest (1187 cases) |
| `test_text_concepts` | 12 | bytes vs codepoints vs clusters vs columns, VS15/VS16, Indic conjuncts, wide graphemes on screen |
| `test_style` | 9 | style specs, colors, ordering, merging |
| `test_screen` | 13 | cells, wide chars, half overwrites, clipping, boxes, diffs, cursor |
| `test_render_regions` | 2 (+40 loop) | terminal-model application of escapes; regional vs full diff on reproducible random screens |
| `test_input` | 17 | keys, modifiers, navigation, alt, split sequences, mouse, wheel, paste |
| `test_widgets` | 19 | box layout, focus, button, input, list, menu, checkbox, table, progress |
| `test_widgets2` | 25 | tabs, tree, radio, slider, sparkline, select, dialog, tooltip, markdown, editor, explorer |
| `test_engine` | 21 | constraints, grid, clipping, scroll view, split pane, layers, mouse capture, regions, capture phase |
| `test_reactive` | 13 | signals, computed, effects, batching, stores, widget bind/dispose |
| `test_process` | 8 | exit codes, output capture, polling, timeouts, cancellation, cwd, job manager |
| `test_app` | 9 | headless runs, focus, typing, mouse, Ctrl-C, timers, resize, paste |
| `test_luamake` | 16 | DSL, deps/cycles, rules, options/modes/OS conditionals, diagnostics, incremental, hooks, clean |
| `test_native` | 11 | real C builds, static/shared artifacts, depfiles, flags, spaces, errors, parallel scheduler |
| `test_package` | 14 | SHA-256 both primitive paths, semver, lockfile, offline, archive integrity, unsafe tar, removal |

## Known gaps

- ARM64, macOS and Windows were not run.
- Remote HTTP packages were verified manually against a local
  `python3 -m http.server`, not against real internet repositories.
- No differential test against real xmake (not installed).
- One non-reproducible failure ("paths with spaces") was observed once under
  a killed/leftover run and never reproduced in four subsequent full runs;
  recorded here instead of being hidden.
- No long soak/leak test beyond the benchmark peak RSS and pty sessions.
- Large-document editing is covered by editor tests and a 10k-line capture,
  not by a dedicated performance suite yet (pending).
