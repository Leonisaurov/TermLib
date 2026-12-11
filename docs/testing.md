# Testing

## Running the suite

```sh
lua tests/run.lua        # default interpreter (Lua 5.5 here)
lua5.4 tests/run.lua
luajit tests/run.lua
lua bin/luamake test    # same suite through the build tool
python3 tests/pty_test.py   # real pty: keyboard, mouse, resize
```

The runner sets up `package.path` itself, so it works from any directory.
Each pty run is unique per process, so interpreter runs can be executed in
parallel without sharing fixture directories.

## What is covered

204 Lua tests (all passing on Lua 5.5, Lua 5.4 and LuaJIT at the time of
writing):

| Suite | Tests | Covers |
| --- | --- | --- |
| `test_utf8` | 13 | UTF-8 decode/encode, invalid sequences, overlongs, surrogates, iteration, slicing |
| `test_wcwidth` | 8 | codepoint widths, truncation, fitting, column slicing |
| `test_unicode` | 16 | grapheme segmentation (combining, CRLF, Hangul, emoji modifiers, ZWJ, flags), width policies, cluster-safe truncation |
| `test_style` | 9 | style specs, colors, canonical order, merging, raw SGR |
| `test_screen` | 13 | cells, wide characters, half-overwrites, clipping, boxes, diff rendering, cursor |
| `test_input` | 17 | keys, arrows, modifiers, navigation/function keys, alt, split sequences, mouse, wheel, paste, token encoding |
| `test_widgets` | 19 | box layout, focus collection, button, input, list, menu, checkbox, table, progress |
| `test_widgets2` | 25 | tabs, tree view, radio, slider, sparkline, select popup, dialog, tooltip, markdown, editor (undo/redo/selection/graphemes), file explorer |
| `test_engine` | 21 | constraints, grid tracks, clipping, scroll view, split pane, layers, mouse capture, dirty regions, capture phase |
| `test_reactive` | 13 | signals, subscribers, computed caching/chaining/cycles, effects, batching, stores, widget bind/dispose |
| `test_app` | 9 | headless runs, focus ring, typing/submit, mouse click, Ctrl-C, timers, resize, paste |
| `test_luamake` | 16 | DSL loading, deps/cycles, rule hooks, options/modes/OS conditionals, unsupported diagnostics, incremental rebuild, phony hooks, clean |
| `test_native` | 11 | real C compilation, static lib, executable, shared lib + host program, depfile header tracking, flag invalidation, spaces in paths, compile error diagnostics, parallel scheduler |
| `test_package` | 14 | SHA-256 vectors (both primitive paths), semver, lockfile resolution, offline reuse, archive integrity, unsafe tar rejection, package removal |

`tests/pty_test.py` adds three real-terminal scenarios: keyboard activation
and Ctrl-C restore, mouse click, and resizing while running.

## What is not covered (honest gaps)

- PUC Lua 5.1, 5.2 and 5.3 are not installed here, so they were not run
  (LuaJIT covers the 5.1 API; see [compatibility.md](compatibility.md)).
- Windows and macOS were not tested.
- Remote HTTP packages were verified manually against a local
  `python3 -m http.server` (not part of the Lua suite, which covers local and
  archive repositories); real internet repositories were not exercised.
- No differential test against real xmake (not installed).
- No long-running soak/leak test beyond the benchmark process peak memory
  (17.1 MB on Lua 5.5) and the pty sessions.
- Images/OSC features are out of scope.

## Interpreting results

The harness prints `N passed, M failed` and exits non-zero on failure. Test
output includes build logs from fixture projects; that is expected.
