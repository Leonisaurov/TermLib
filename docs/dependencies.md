# External dependencies

All production code of TermLib and luamake is written in Lua. The following
ordinary system tools are used where the Lua standard library offers no
reasonable alternative. Nothing is a Lua C module, FFI binding or embedded
runtime.

## Used by the libraries/tools at runtime

| Tool | Used by | Why | If missing |
| --- | --- | --- | --- |
| `stty` | TermLib POSIX backend | raw mode, timed reads, terminal size; pure Lua cannot call termios | falls back to the plain-text backend if stdin/stdout are not a tty; on a tty without `stty`, interactive mode cannot work |
| shell `test`, `command -v`, `uname` | detection | tty/toolchain/OS/arch detection | defaults (80x24, "unknown" OS) |
| `find` | luamake glob, FileExplorer | directory listing; pure Lua has no `readdir` without `lfs` | globs and the file explorer cannot list directories |
| `mkdir`, `cp`, `rm`, `mv`, `chmod` | luamake file operations | filesystem manipulation | affected task fails with an error |
| `tar` (+ gzip) | luamake packages, `package` task | archive extraction/creation | package tasks fail; directory packages still work |
| `curl` | luamake remote package repositories | HTTP(S) fetch | local/`file://` repositories and offline mode still work |
| `gcc`/`g++` or `clang`/`clang++`, `ar` | luamake native targets | compiling and archiving C/C++ | only needed for native targets; Lua-only projects do not use them |
| `sha256sum` | **not used** | integrity uses the pure-Lua SHA-256 implementation | – |

The `dumb` terminal backend needs none of these: it reads key tokens from
lines and prints the final frame as text.

## Used by tests and documentation tooling only

| Tool | Where | Why |
| --- | --- | --- |
| Python 3 | `tests/pty_test.py` | drives a real pty (keyboard, mouse, resize) |
| Python 3 + Pillow | `tools/frames_to_gif.py` | renders captured frames to GIF/PNG |
| `script`, `python3 -m http.server` | manual verification | pty and local HTTP package repository checks |
| `file`, `stat`, `date` | tests | artifact type checks, mtimes, wall time |
| `ffmpeg`, ImageMagick | not used | checked for availability; the GIF is produced with Pillow |

These are development/audit tools, not part of the shipped implementation.

## Repository layout

```
src/termlib/        TermLib library (Lua)
luamake/            luamake build tool (Lua)
bin/luamake         launcher (Lua script)
studio/             TermLib Studio demo (Lua)
examples/           example apps (Lua)
tests/              Lua test suite + pty test (Python, tooling)
tools/              documentation capture tooling (Lua + Python)
benchmarks/         benchmark scripts (Lua)
docs/               documentation, captures, generated GIF/PNG/SVG
xmake.lua           project definition executed by luamake
```
