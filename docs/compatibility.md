# Compatibility matrix

## Lua interpreters

TermLib and luamake are written in portable Lua 5.1-compatible code: no
`goto`, no required bitwise operators, no `utf8` library, no `table.unpack`
assumption. File/loading APIs are adapted at runtime (`setfenv`/`loadfile`
with an environment on 5.1, `loadfile(path, "t", env)` on 5.2+).

The PUC releases were downloaded from lua.org and built in an isolated
directory (`build/interpreters/`, not installed system-wide) for this audit.

| Interpreter | Status | Result |
| --- | --- | --- |
| Lua 5.1.5 (PUC, built locally) | verified | 328 passed, 0 failed |
| Lua 5.2.4 (PUC, built locally) | verified | 328 passed, 0 failed |
| Lua 5.3.6 (PUC, built locally) | verified | 328 passed, 0 failed |
| Lua 5.4.9 (system) | verified | 328 passed, 0 failed |
| Lua 5.5.1 (system) | verified | 328 passed, 0 failed |
| LuaJIT 2.1 (Lua 5.1 API) | verified | 328 passed, 0 failed |
| Fengari (Lua 5.3 in JS) | not tested | no run was made |

LuaJIT is reported separately from PUC Lua 5.1: they are not identical
(number formatting, tail calls, bitwise extensions). Real differences found
and fixed across generations:

- LuaJIT supports bitwise operators but returns signed 32-bit values
  (normalized to unsigned in the SHA-256 primitives).
- LuaJIT's `io.popen():close()` discards the child exit status (the process
  engine reads an explicit status marker instead).
- PUC 5.1's `load` only accepts a reader function (a `loadstring` shim is
  used).
- Lua 5.5 makes `for` loop variables const (a generator script was fixed).

## Platforms

| Platform | TermLib | luamake | Notes |
| --- | --- | --- | --- |
| Linux x86_64 | ✅ verified | ✅ verified | 328 tests, pty tests, native gcc/clang builds, packages, parallel builds |
| Linux ARM64 | ✅ verified under QEMU | ✅ verified under QEMU | cross-built with aarch64 GCC 16, executed with qemu-aarch64; 328 tests with the ARM64 Lua 5.3.6. Emulation only, not hardware |
| macOS | 🟡 expected | 🟡 expected | POSIX backend and clang pipeline should work; untested |
| Windows | 🟡 partial | ❌ unsupported | TermLib: plain-text fallback only without a custom backend. luamake assumes a POSIX shell |
| Android/Termux | ⬜ Termux app not tested | 🟡 Android ARM64/Bionic verified under QEMU (328 tests); the Termux app itself was not validated | NDK cross-build, Bionic libc; `tools/termux-check.lua` is ready for a real device |

## Terminal capabilities

Implemented: ANSI/VT sequences (SGR, cursor movement, alternate screen,
bracketed paste, SGR mouse), 16/256/true-color styles, configurable width
policy, Unicode 15.1.0 grapheme segmentation (official conformance test: 1187
cases, 0 failed), focus in/out events, the kitty keyboard protocol
(disambiguate flag), OSC 8 hyperlinks and an OSC 52 clipboard write that is
denied by default (`termlib.caps`).

| Environment | Status | Evidence |
| --- | --- | --- |
| tmux 3.8, Linux x86_64 | ✅ verified | `examples/hello.lua` run inside a real tmux pane: alternate screen, diff rendering, Tab/Enter input, clean quit |
| Real PTY (terminal model) | ✅ verified | `tests/pty_test.py`: 4 scenarios |
| xterm-compatible / GNOME Terminal | ⬜ not run | no graphical display on this host |
| kitty 0.51.1 / foot 1.28.0 | ⬜ not run | installed, but both need a graphical display; the binaries alone prove nothing |
| Termux | ⬜ not run | no Lua interpreter on the device (see portability) |
| Dumb/plain fallback | ✅ verified | unit tests (`plain`, no protocols) |
| 16-color / no truecolor | ✅ verified | unit tests of the capability matrix and style fallback |
| truecolor | 🟡 environment-dependent | detected from `COLORTERM`; not visually captured here |
| kitty keyboard / focus / OSC 8 / OSC 52 | 🟡 sequences unit-tested | real-terminal support not verified; OSC 52 is deny-by-default |

No image protocols are implemented. A capability is never claimed as tested
just because the terminal binary is installed.

## API compatibility

The first-generation widget API is preserved. The second generation added
modules and widgets without removals. `tui.input` is the Input widget
constructor; the key/mouse parser module is `tui.keys`.
