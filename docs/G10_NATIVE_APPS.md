# G10.4 native applications: what was verified

`tools/g10_native_apps.lua` compiles each TermLib application with LuaNC
(manifest with every module root and the module list for dynamic requires)
and runs the binary on a real PTY (80x24, `TERM=xterm-256color`). Compilation
alone is not counted as success.

Command:

```sh
lua5.4 tools/g10_native_apps.lua            # all six
lua5.4 tools/g10_native_apps.lua --only notes
```

## Result

| Application | Compiles natively | Draws on a PTY | Exits on a key |
| --- | --- | --- | --- |
| Notes | yes | yes (full screen, status bar) | no |
| DB Explorer | yes | yes | no |
| Log Viewer | yes | yes | no |
| Files | yes | yes (39 KB of frames) | no |
| Monitor | yes | yes (66 KB of frames) | no |
| Studio | yes | yes | no |

The native binaries enter the alternate screen, put the terminal in raw
mode and render the real UI. None of them terminates on Ctrl-Q, Ctrl-C, `q`
or Escape; the harness has to send SIGTERM (the recorded exit is negative).

## Evidence of the cause (not attributed beyond it)

The native Notes process is in state `R` with **2.86 s of CPU in 3 s of
wall time** while no key is being sent: it spins instead of blocking. The
event loop calls `terminal:read(1)` (`io.stdin:read(1)`); when the native
runtime returns immediately instead of blocking for input, the loop keeps
advancing timers and never consumes a key. This is a LuaNC runtime I/O
semantics gap, reproducible with the native binary alone.

The interpreted Notes, driven by the same PTY harness, exits on Ctrl-Q
(with exit code 1). Native and interpreted therefore **differ in
behaviour**, which is exactly what this check is for; it is not declared
fixed.

## What is already fixed here

- The entry scripts assumed `package.path` exists; the native runtime
  deliberately has no search path (L-007). They now use
  `(package.path or "")`, so the native binaries start and render.
- The PTY harness sets the window size, `TERM`, `COLUMNS`/`LINES` and keeps
  draining the terminal while the application runs (a full PTY buffer was
  deadlocking the biggest UIs).

## Next step

LuaNC's `io.stdin:read(n)` must block on a terminal file descriptor (and
respect non-blocking mode only when the file really is non-blocking). Once
that is fixed, the same tool re-runs all six applications and the exit
codes can be compared with the interpreted runs.
