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
| Lua 5.1.5 (PUC, built locally) | verified | 324 passed, 0 failed |
| Lua 5.2.4 (PUC, built locally) | verified | 324 passed, 0 failed |
| Lua 5.3.6 (PUC, built locally) | verified | 324 passed, 0 failed |
| Lua 5.4.9 (system) | verified | 324 passed, 0 failed |
| Lua 5.5.1 (system) | verified | 324 passed, 0 failed |
| LuaJIT 2.1 (Lua 5.1 API) | verified | 324 passed, 0 failed |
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
| Linux x86_64 | ✅ verified | ✅ verified | 324 tests, pty tests, native gcc/clang builds, packages, parallel builds |
| Linux ARM64 | ✅ verified under QEMU | ✅ verified under QEMU | cross-built with aarch64 GCC 16, executed with qemu-aarch64; 324 tests with the ARM64 Lua 5.3.6. Emulation only, not hardware |
| macOS | 🟡 expected | 🟡 expected | POSIX backend and clang pipeline should work; untested |
| Windows | 🟡 partial | ❌ unsupported | TermLib: plain-text fallback only without a custom backend. luamake assumes a POSIX shell |
| Android/Termux | ⬜ Termux app not tested | 🟡 Android ARM64/Bionic verified under QEMU (324 tests); the Termux app itself was not validated | NDK cross-build, Bionic libc; `tools/termux-check.lua` is ready for a real device |

## Terminal capabilities

- ANSI/VT sequences (SGR, cursor movement, alternate screen, bracketed paste,
  SGR mouse).
- 16/256/true-color styles, subject to the terminal.
- Width policy configurable for terminals that disagree on emoji/ambiguous
  widths.
- Unicode 15.1.0 grapheme segmentation (official conformance test: 1187
  cases, 0 failed).
- No image protocols, terminal focus events or OSC clipboard.

## API compatibility

The first-generation widget API is preserved. The second generation added
modules and widgets without removals. `tui.input` is the Input widget
constructor; the key/mouse parser module is `tui.keys`.
