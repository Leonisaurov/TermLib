# LÖVE Native (experimental phase)

Status: L1, L2, engine threads (the L3 fixture) and video work.  The
authentic LÖVE 11.5 engine is built against the SDK, the engine snippets and
the games are AOT-compiled (from a versioned project manifest, or from a game
directory for the corpus), and the graphical runs are automated under Xvfb
with software OpenGL.  L1 proves a
window, delta-time updates, keyboard input, a collision, framebuffer and X11
captures and a clean exit.  L2 (`examples/love_native2`) adds images, quads,
fonts, a canvas, a shader, a camera transform, audio effects and music,
`love.physics` with contacts, mouse input, a window resize and a persisted
high score, and the same game runs under conventional LÖVE as the
reference.  L3 (`examples/love_native3`) runs four engine thread states over
channels, reports a thread error and restarts the game; three consecutive
processes are checked and conventional LÖVE agrees on every value.  The
corpus (`corpus/README.md`) runs unmodified external games, and
`examples/love_video` decodes an Ogg/Theora stream and reads the drawn
pixels back, and `examples/love_joystick` sees SDL's virtual joystick (a test
hook, since CI has no gamepad).  CI (`love-native` job) runs them; `HANDOFF.md` records the
last result.  The `love-native-windows` job builds the same engine under
MSYS2/MinGW-w64, packages a Windows x86-64 distribution and runs it in a
clean directory (`PACKAGING.md` section D); no platform is called supported
before such a run exists.  Heavy builds and graphical tests belong to GitHub
Actions.

## 1. Objective

Run LÖVE games through **real AOT compilation with the authentic engine**:
the original LÖVE C++ engine, the game's Lua compiled by LuaNC into native
code, and **no Lua interpreter, no LuaJIT, no interpreted bytecode and no
dynamically executed source** in the running product.

Non-goals: reimplementing LÖVE; binary compatibility with LuaJIT modules;
keeping the engine's run-time Lua snippets as source.

## 2. Research (I1.0-style survey)

Pinned sources inspected for this document:

| Source | Version / commit | License |
| --- | --- | --- |
| `love2d/love` | release 11.5, commit `6eb8d546736d5915a8b5af30b2cf33456dfdcb1a` | zlib |
| `love2d/love` (medium-term target) | 12.0 dev, commit `ad0304f286a863108f69afe32f60f230ffe6eaf2` | zlib |
| `love2d/megasource` (12.0 path, not used for L1) | commit `14937cda16712142223af85301d261153a35719b` | per bundled library |

### 2.1 Engine shape

- C++17 (12.0) / C++11 (11.5), CMake.  `liblove` is a library; `love` (and
  `lovec` on Windows) are the executables.  On Android `love` is a shared
  library.  L1 builds 11.5 with distribution SDL2; see `love/README.md` for
  why the 12.0-dev + Megasource pin was not the first base.
- 21 module directories under `src/modules/` (the core `love` module plus
  20 subsystems): `audio data event filesystem font graphics image joystick
  keyboard love math mouse physics sensor sound system thread timer touch
  video window`.
- Each module is a `<name>_root` static target plus one backend target
  (`_sdl`, `_opengl`, `_vulkan`, `_metal`, `_openal`, ...) glued by an
  `INTERFACE` target.  Third-party code is separate targets
  (`love_3p_box2d`, `love_3p_physfs`, `love_3p_luasocket`, ...).
- Lua dependency: **LuaJIT / Lua 5.1 API** (`LOVE_JIT` option, default ON
  except Apple).  The engine has `LUA_VERSION_NUM` branches for 5.1-5.4;
  the bundled `lua53` library is only used for `string.pack`/`utf8`.
- The engine uses **126 distinct `lua_*`/`luaL_*` symbols**.  The heaviest:
  `luaL_checknumber` (549), `lua_pushnumber` (538), `lua_pushstring` (250),
  `luaL_error` (248), `lua_pop` (216), `luaL_checkstring` (206),
  `lua_isnoneornil` (172), `lua_pushinteger` (167), `luaL_checkinteger`
  (152), `lua_gettop` (134), `lua_setfield` (132), `lua_rawgeti` (104).

### 2.2 Boot path and the embedded Lua snippets

`src/love.cpp` creates the state with `luaL_newstate` + `luaL_openlibs`,
preloads `love`, then loads the embedded `boot.lua` with
`luaL_loadbuffer`.  Boot requires the modules, loads `main.lua` through
`love.filesystem.load` (which is `luaL_loadbufferx`), registers callbacks
(`love.draw`, `love.update`, ...) and enters the event loop.

At least thirteen Lua snippets are loaded at run time and must be precompiled
in an AOT build (scanned from `#include "*.lua"`): `boot.lua`,
`callbacks.lua`, `arg.lua`, `jitsetup.lua`, `nogame.lua`, `wrap_Event.lua`,
`wrap_Math.lua`, `wrap_Graphics.lua`, `Video.lua`, `ImageData.lua`,
`RandomGenerator.lua`, `Data.lua`, `SoundData.lua`.
Game code additionally comes from `love.filesystem.load`/`require`.

### 2.3 Dependencies (Megasource and LÖVE's own libraries)

The 12.0 path pins through Megasource: zlib 1.3.1, Lua 5.1.5, LuaJIT
2.1.1734355927, libogg 1.3.2, libvorbis 1.3.5, libtheora 1.1.1, freetype
2.13.2, SDL2 2.28.5, SDL3 3.4.10, OpenAL-soft 1.24.3, libmodplug 0.8.8.4.
L1 (11.5) uses the Ubuntu packages of the same libraries, listed in the
`love-native` CI job.  LÖVE additionally
vendors box2d, PhysFS, enet, luasocket, luahttps, lz4, lodepng, qoi,
simplewebp, tinyexr, xxHash, volk, VMA, glslang, SPIRV-Cross, Wuff, glad,
stb, utf8, dr_flac/dr_mp3.
Megasource itself builds the third-party targets and then `add_subdirectory`
of LÖVE when `MEGA_LOVE` points at it; the final targets are still
`liblove`, `love`, `lovec`.

## 3. Lua 5.1 compatibility layer

LÖVE is written against the Lua 5.1 API.  The plan is **source
compatibility**, not binary compatibility with LuaJIT: the engine is
recompiled against the LuaNC SDK.

| API group | Used by LÖVE | SDK today | Plan |
| --- | --- | --- | --- |
| state: `luaL_newstate`, `luaL_openlibs`, `lua_close` | `love.cpp`, thread states | yes (host entry points) | keep; one `lnc_state` per engine/thread state |
| `luaL_register`, `lua_objlen`, `lua_cpcall` | module setup, 5.1 helpers | yes (aliases) | keep |
| `luaL_requiref`, `luaL_setfuncs`, `luaL_newlib` | engine glue | yes | keep |
| userdata, metatables, `luaL_newmetatable`, `luaL_checkudata` | every module | yes | keep |
| `luaL_Buffer` | data module (`luaL_Buffer_53` is its own) | yes (5.4 shape) | LÖVE branches on `LUA_VERSION_NUM`; compile with 504 and audit each use |
| `lua_newthread`, `lua_resume`, `lua_yield`, `lua_getctx`, `lua_status`, `lua_isyieldable` | coroutine/thread plumbing | no | **hard item**: a per-coroutine API state (one adapter stack per `lnc_thread`, registry-keyed) and continuation frames for `lua_pcallk`/`lua_callk` |
| `lua_pcallk`/`lua_callk` continuations | 2 uses | partial (runs to completion) | implement `lua_KFunction` resumption if the 2 uses need it |
| `luaL_loadbuffer(x)` | boot, game, eight snippets | n/a by AOT contract | replace every call site with an AOT registration: snippets and game modules are compiled ahead of time; no source is loaded |
| `lua_atpanic`, `lua_getctx` | misc | no | panic stub; `getctx` only with continuations |
| `lua_pushthread`, `lua_tothread`, `lua_newthread` | threads | no | same per-coroutine work |

The engine also needs `LUA_VERSION_NUM` to be a 5.4-shaped number for its own
`#if` branches to select the modern code paths; that is why the SDK reports
504 while providing the 5.1 aliases.

Deliverable for L1: the smallest patch set to LÖVE that replaces the boot
path and the `luaL_loadbuffer` call sites, kept as a documented diff in
`compiler/interop/love/patches/` (not a fork).

## 4. AOT game architecture

```
love executable (authentic C++ engine)
  + liblove built against the LuaNC SDK (runtime = LuaNC, not LuaJIT)
  + native boot (C) replacing boot.lua
  + AOT module registry: every embedded snippet and every game module
    compiled by LuaNC into native closures
  + love.filesystem for ASSETS only (images, audio, fonts, data)
```

- The game's `main.lua` and its `require` graph are compiled ahead of
  time.  `love.filesystem.load("x.lua")` and `require("x")` resolve through
  the AOT registry; a name that was not compiled is an error, never an
  interpretation.
- Callbacks are ordinary native closures registered in the global table
  (`love.draw = <native fn>`), so the engine's event loop calls them
  through the same C API as any C function.
- `love.event` / `love.timer` drive the update loop; nothing in the loop
  dispatches bytecode.
- The eight embedded snippets are precompiled too, so `luaL_loadbuffer` is
  never needed at run time.

## 5. Milestones

| Phase | Goal | Done when |
| --- | --- | --- |
| **L0** | Host embedding | `luaL_newstate`/`openlibs`/`close` + a native module run outside generated code (done: `tests/host_test.c`) |
| **L1** | Minimal window game | authentic `liblove` + `love` link against the SDK; native boot; `examples/love_native/main.lua` opens a window, draws, processes keys, updates; screenshot test in CI |
| **L2** | Images, fonts, audio, filesystem | image/sound/audio/font/filesystem modules; PNG/WAV assets served by PhysFS; no Lua source at run time (done: `examples/love_native2`, verified in CI) |
| **L3** | Physics, shaders, video | box2d and the GLSL pipeline run in L2; theora playback done (`examples/love_video`, `love/love_native_video.sh`: decoded pixels read back from a canvas, conventional LÖVE agrees) |
| **L4** | Threads and full ecosystem | `love.thread` OS threads done (`examples/love_native3`); LuaSocket in the SDK; enet/https and per-coroutine API state remain |

The first game is deliberately minimal and original (a bouncing ball with
FPS text and Escape to quit).  Each later phase adds one engine capability
and one automated test.

## 6. CI and graphical validation

- **Build**: Linux x86-64 first (the `love-native` job), then Windows
  x86-64 under MSYS2/MinGW-w64 (the `love-native-windows` job); both are
  heavy and run only in GitHub Actions.
- **Headless graphics**: `xvfb-run` + Mesa `llvmpipe` (software OpenGL) for
  the window/GL tests; `SDL_VIDEODRIVER=dummy` for logic-only tests.
- **Automated graphics test**: the game renders a fixed frame, calls
  `love.graphics.captureScreenshot`, writes PNG, and the CI compares pixel
  statistics (not an exact hash: llvmpipe is deterministic on one runner
  image but not across versions).  The test asserts the ball moved after
  synthetic key events and that the frame is not blank.
- **Input test**: a scripted event queue injects key/mouse events (SDL
  events can be pushed with `SDL_PushEvent` from a test harness or via
  Xdotool against Xvfb).
- Every graphical claim is from CI, never from a developer machine.

## 7. Evidence of "no hidden interpreter"

The L1 acceptance report must include, from the CI artifact:

1. `ldd love-native` shows no `liblua`, `libluajit`, `liblove` Lua runtime.
2. `nm love-native` has no `luaV_`, `luaD_`, `luaU_`, `luaJIT_*` symbols; the
   only `lua_*` symbols are the SDK adapter (its list is in the report).
3. `strings`/`objdump` find no Lua bytecode signature (`\x1bLua`), no
   `main.lua` source text and no `luaL_loadbuffer` reachable for game code.
4. A "poisoned loader" run: the SDK's load functions return errors, the
   game still runs and draws.
5. The AOT manifest (function count, source names) is emitted by the
   compiler and checked against the executable's embedded marker table.
6. The screenshot test proves the game's own `love.update`/`love.draw`
   native functions executed (ball moved between frames).

## 7b. Run-time code entry points and their AOT status

| Entry point | What it does | Strict AOT status | Native Dynamic |
| --- | --- | --- | --- |
| `love.filesystem.load(name)` | loads a Lua file from the game source | the file must be in the AOT registry; otherwise `name: not compiled ahead of time (strict AOT)` | compiles the chunk on the fly, explicitly |
| `require(name)` | module search | `package.preload` first (engine + AOT game modules); an uncompiled file is rejected | as above |
| `load`, `loadstring`, `loadfile`, `dofile` | standard-library loaders | rejected by the SDK's `luaL_loadbufferx`/`luaL_loadfilex` with the same diagnostic | dynamic backend |
| `love.thread.newThread(code_string)` | a thread whose body is a string | rejected: the string is not known at build time | explicit dynamic mode only |
| `love.thread.newThread(file)` | a thread from a file | the file is compiled as a module and registered by name | same |
| `love.event.quit("restart")` | re-runs the boot path | supported: boot is a native function; no source is re-read | same |
| `love.run = function()` | a user override of the main loop | supported: it is an ordinary Lua function compiled with the game | same |
| `love.graphics.newShader(glsl)` | GLSL, not Lua | supported (the shader compiler is the engine's) | n/a |
| `string.dump` | bytecode export | not available (the runtime has no bytecode) | n/a |

The rule is the same everywhere: a chunk that cannot be determined at
compile time is a **diagnostic**, and the dynamic backend is an explicit
mode the user asks for - never a fallback the executable takes silently.

## 8. Risks and effort

| Risk | Impact | Mitigation |
| --- | --- | --- |
| Lua 5.1 vs 5.4 API differences in the engine | high | the SDK reports 504 and provides 5.1 aliases; audit each `LUA_VERSION_NUM` branch |
| `lua_newthread`/`resume`/`yield` and continuations | high | per-coroutine adapter state design; L4, not needed for L1 |
| LÖVE's run-time loading of eight snippets | medium | precompile them with LuaNC and patch the call sites |
| Graphics tests in CI | medium | Xvfb + llvmpipe + pixel statistics |
| Build weight (Megasource) | medium | CI only; cache the CMake build |
| Bundled library licenses | medium | record every dependency and license before distributing |

Rough effort: L1 is the expensive first step (engine build + boot patch +
minimal API), L2-L3 are mostly integration, L4 is the hard runtime work
(threads/coroutines).  No phase is claimed before its CI evidence exists.
