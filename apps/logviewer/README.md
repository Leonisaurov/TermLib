# Log Viewer

Explore large log files and follow them in real time, built only on the public
TermLib API.

## Install and run

The viewer needs TermLib and nothing else. Install TermLib into a prefix (or
point `LUA_PATH` at a source checkout) and run `main.lua`:

```sh
# from the TermLib repository
lua bin/luamake install /opt/termlib termlib

# anywhere
LUA_PATH='/opt/termlib/lib/?.lua' lua /path/to/logviewer/main.lua /var/log/app.log
```

`main.lua` adds its own directory to `package.path`, so the `logviewer/`
package next to it is found automatically; TermLib comes from `LUA_PATH`.
From the repository checkout the app also finds `src/` by itself:

```sh
lua apps/logviewer/main.lua path/to/file.log
```

luamake can also build a launcher for the app (see `xmake.lua`):

```sh
cd apps/logviewer && lua ../../bin/luamake build   # build/bin/logviewer
```

## Controls

| Key | Action |
| --- | --- |
| `Ctrl-O` | Open a log file |
| `Ctrl-F` | Focus the text filter (substring, case-insensitive) |
| `Ctrl-S` | Focus the search box; `Enter` jumps to the next match |
| `Ctrl-N` / `Ctrl-P` | Next / previous search match |
| `Ctrl-K` | Cycle the level filter: all → info → warn → error |
| `Ctrl-J` | Cycle JSON Lines mode: raw → parse → compact rendering |
| `Ctrl-T` | Pause or resume following the file |
| `Ctrl-B` | Toggle a bookmark on the selected line |
| `F6` | Jump to the next bookmark |
| `Ctrl-E` | Export the current view to a file |
| `F5` | Reload and resume following |
| `Ctrl-Q` | Quit |

The filter and the level filter combine: a line must satisfy both. Search
matches are highlighted in the list without changing the text.

## Architecture

- `logviewer/logfile.lua` – the data layer. A sparse index stores the byte
  offset of every 1000th line; any line is read on demand by seeking to the
  nearest checkpoint. Appends are consumed in bounded chunks, keeping the
  incomplete last line between reads. Rotation and truncation are detected by
  comparing the path's size and first bytes with what was indexed.
- `logviewer/scanner.lua` – an incremental scan with a predicate. `step()`
  processes a bounded number of lines per UI tick and keeps at most
  `max_matches` matches (the view is then marked truncated).
- `logviewer/app.lua` – the widget tree: a virtualized list over the view, a
  dock with the messages panel, and a `tick()` that indexes, scans and exports
  one bounded unit at a time. Exports capture the view they started from.

## Cost model (bounded, not constant)

- Index: one number per 1000 lines (a 10M-line file ≈ 10k entries).
- Line cache: at most 1024 entries **and** 8 MiB.
- Retained partial line: at most 1 MiB (`MAX_LINE`); longer lines are shown
  truncated with `…`, and their full length is still tracked for offsets.
- Scanner matches: at most 200 000 line numbers.
- Messages: the last 200 entries.

Memory is proportional to the index and the caches above, not to the file
size; the file itself is never loaded whole.

## Known limits

- A file rewritten in place with the same first 64 bytes and a larger size is
  indistinguishable from an append by pure Lua; it is treated as an append.
- Level detection is best-effort (bracketed or word-bounded tokens); JSON
  Lines mode reads `level`/`severity`/`lvl`/`loglevel` fields.
- Search is a literal, case-insensitive substring, not a regular expression.
- Log content is sanitized before rendering: terminal control sequences in a
  log line are displayed as visible markers, never executed.
