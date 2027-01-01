# Experimental strict-AOT Raylib bridge

This first native-library slice is deliberately link-time and opt-in. Build
with `luanc compile game.lua --aot=strict --raylib -o game` on a host with
Raylib development files. The backend compiles `luanc_raylib.c` against
`raylib.h`, links Raylib into the executable, and registers a `raylib` table
before the Lua entry chunk starts. Normal builds do not compile or link the
bridge. Dynamic/shared mode rejects `--raylib`.

`LUANC_CFLAGS` may supply include and library search paths. The default
`LUANC_RAYLIB_LDFLAGS` is `-lraylib`; replace it when a static Raylib build
needs additional platform libraries. Both settings participate in the
build identity. The Raylib bridge object is rebuilt because the compiler
does not fingerprint external headers. Whole-executable caching is disabled
unless the caller sets a stable `LUANC_RAYLIB_ID` for the installed Raylib
headers and library; that identifier participates in the cache key. Example
for a local static desktop build:

```sh
LUANC_CFLAGS='-I/path/to/raylib/src -L/path/to/raylib/src' \
LUANC_RAYLIB_LDFLAGS='-L/path/to/raylib/src -lraylib -lGL -lm -lpthread -ldl -lrt -lX11' \
luanc compile game.lua --aot=strict --raylib -o game
```

Exposed calls are:

- `raylib.open_window(width, height, title)` (one process-wide window)
- `raylib.is_window_ready()` and `raylib.window_should_close()`
- `raylib.set_target_fps(fps)` (1 through 240)
- `raylib.begin_drawing()` / `raylib.end_drawing()`
- `raylib.clear_background(r, g, b, a)`
- `raylib.draw_text(text, x, y, size, r, g, b, a)`
- `raylib.draw_rectangle(x, y, width, height, r, g, b, a)` (positive size)
- `raylib.key_pressed(key)` and `raylib.close_window()`
- `raylib.KEY_SPACE` and `raylib.KEY_ESCAPE`

Arguments are checked integers within explicit ranges; draw strings must be
NUL-free. Drawing calls must be bracketed, and the application closes its
window explicitly. This is not the Lua 5.4 C API, `package.loadlib`, a general
FFI, an automatic resource manager, or a security boundary. Textures, audio,
graphics handles, callbacks, multiple windows, and arbitrary Raylib symbols
are not exposed yet. Default native behavior and strict AOT without the flag
remain unchanged.

`compiler/tests/raylib_window.lua` is the executable fixture. It opens a
window, draws text and a moving colored rectangle, verifies an invalid zero
width is rejected inside a protected call, receives an injected SPACE
keypress, and closes. The focused workflow pins the official Raylib 5.5 source commit and
uses Xvfb plus xdotool. This qualifies that host's virtual X display only;
it does not qualify a physical GPU/device.
