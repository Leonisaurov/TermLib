# LOVE Native build integration

The authentic LÖVE engine is built against the LuaNC SDK and the game runs as
AOT-compiled native code.  Everything here is CI-only: the build needs cmake,
SDL3 and its build dependencies, and the graphical test needs Xvfb with
software OpenGL.

## Pinned sources

| Component | Revision | License |
| --- | --- | --- |
| `love2d/love` | `ad0304f286a863108f69afe32f60f230ffe6eaf2` (12.0-dev) | zlib |
| `love2d/megasource` | `14937cda16712142223af85301d261153a35719b` | per bundled library |

Both are fetched by the workflow; nothing from them is vendored in this
repository.  Why 12.0-dev and not a stable release: the engine has
`LUA_VERSION_NUM` branches for 5.1 through 5.4 and Megasource already provides
the SDL3 it expects.  LuaNC targets Lua 5.4 semantics and reports
`LUA_VERSION_NUM = 504`, so the 5.4 branches are the ones that must be
validated.  A stable 11.x would force the 5.1 branches and SDL2.  The
revision is pinned, so the moving development branch is reproducible.

## The patch set

`patches/0001-luanc-native.patch` is the complete change to LÖVE's source:

1. `CMakeLists.txt`: build the SDK (`LUANC_SDK_DIR`) and link
   `lovedep::Lua` to the `luanc` target instead of LuaJIT/Lua 5.1; add the
   generated AOT registry (`LUANC_AOT_SOURCE`) to the `love` executable.
2. `src/love.cpp`: call `lnc_aot_setup` after `require "love"`.
3. `src/common/runtime.cpp`: `luax_runwrapper` asks the AOT registry by
   filename before falling back to `luaL_loadbuffer`.
4. `src/modules/love/boot.lua`: the main-module checks accept the AOT
   registry (`love._aot_game`) instead of requiring `main.lua` on disk.

The patches are a documented diff, not a fork; `git apply` is the only step
the workflow performs on the LÖVE checkout.

## How the Lua side becomes native

`compiler/interop/tools/love_aot.lua` compiles the engine's 13 embedded Lua
snippets and the game's `.lua` modules with LuaNC, then emits one C file with:

- `lnc_aot_open(S, name, out)`: resolves `script:<file>` and
  `game:<relative path>` to a native closure;
- `lnc_aot_push_named(L, name)`: the entry used by `luax_runwrapper`;
- `lnc_aot_setup(L)`: registers the game modules in `package.preload` and
  sets `love._aot_game`.

The SDK's `luaL_loadbufferx`/`luaL_loadfilex` consult the registry through
`lnc_sdk_set_aot_open`.  A chunk that was not compiled ahead of time is
rejected with a strict-AOT diagnostic; there is no fallback to source or
bytecode.  The only exception is the explicit Native Dynamic mode, which this
build does not enable.

## The graphical test

`ci_love_native.sh` builds Megasource + LÖVE, runs the game under Xvfb with
Mesa llvmpipe, sends synthetic key events with xdotool, takes an independent
X11 screenshot, then checks the game's own state log (`run.log`: frames,
elapsed time, key events, ball/paddle positions) and its framebuffer capture
(`frame.png`, non-blank by unique-color count).  The game directory contains
assets only - no Lua source is available at run time.

## Known limits of L1

- One Lua state for the AOT registry: engine threads (L4) that load snippets
  in a second state are refused with a clear message.
- `love.thread` code loaded from strings, `luaL_loadstring` users and any
  other run-time compilation are rejected by contract.
- Coroutine API states are kept until process exit (like a `lua_State*` that
  outlives its thread), and continuations (`lua_pcallk` with a `KFunction`)
  run to completion without resumption.
