# Compatibility matrix

## Lua interpreters

The library is written in portable Lua 5.1-compatible code: no `goto`, no
bitwise operators required, no `utf8` library, no `table.unpack` assumption,
and file/loading APIs are adapted at runtime with `setfenv`/`loadfile` shims.

| Interpreter | Status | Evidence |
| --- | --- | --- |
| Lua 5.5 | ✅ verified | `lua tests/run.lua` → 204 passed, 0 failed |
| Lua 5.4 | ✅ verified | `lua5.4 tests/run.lua` → 204 passed, 0 failed |
| LuaJIT 2.1 (Lua 5.1) | ✅ verified | `luajit tests/run.lua` → 204 passed, 0 failed |
| PUC Lua 5.1 | ⬜ not tested | not installed in this environment; LuaJIT covers the 5.1 API |
| PUC Lua 5.2 | ⬜ not tested | not installed |
| PUC Lua 5.3 | ⬜ not tested | not installed; Fengari (Lua 5.3 in JS) was not run either |
| Fengari (Lua 5.3) | ⬜ not tested | the library avoids 5.3-only features, but no run was made |

LuaJIT is not identical to PUC Lua 5.1 (number formatting, tail calls) and
that distinction is kept: the LuaJIT result is reported as LuaJIT, not as
"Lua 5.1".

Two real portability bugs were found and fixed during the development of this
generation: LuaJIT's 32-bit signed bitwise results (normalized to unsigned) and
Lua 5.1's `io.popen():close()` discarding the child exit status (a status
marker is appended to commands instead).

## Platforms

| Platform | TermLib | luamake | Notes |
| --- | --- | --- | --- |
| Linux (x86_64) | ✅ verified | ✅ verified | pty tests, native gcc builds, packages, full suite |
| macOS | 🟡 expected | 🟡 expected | POSIX backend and gcc/clang pipeline should work; not tested |
| Windows | 🟡 partial | ❌ unsupported | TermLib: plain-text fallback only (no raw mode/timed reads without a custom backend). luamake: POSIX shell utilities assumed |
| BSD | 🟡 expected | 🟡 expected | POSIX, untested |

TermLib's interactive path needs a POSIX tty and `stty`; everywhere else it
falls back to plain text automatically. luamake needs a POSIX shell with
`find`, `mkdir`, `cp`, `rm`, `tar` (and `curl` only for remote package repos).

## Terminal capabilities

- ANSI/VT escape sequences (SGR, cursor movement, alternate screen, bracketed
  paste, SGR mouse).
- 16/256/truecolor SGR styles; the terminal decides what it can display.
- Width policy configurable for terminals that disagree about emoji/ambiguous
  character widths (see [unicode.md](unicode.md)).
- No image protocols, no terminal focus events, no OSC clipboard.

## Widget / API compatibility

The first-generation API (Box, Label, Button, Input, Textarea, List, Menu,
Table, Progress, Checkbox, Spinner, `app.set_root/run`, screen/parser/style
modules) is preserved; the second generation adds modules and widgets without
removing existing behavior. `tui.input` is the Input widget constructor; the
key/mouse parser module is exposed as `tui.keys`.
