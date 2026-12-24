# LOVE Native build integration

The authentic LÖVE engine is built against the LuaNC SDK and the game runs as
AOT-compiled native code.  Everything here is CI-only: the build needs cmake,
SDL2 and its development packages, and the graphical test needs Xvfb with
software OpenGL.

## Pinned source

| Component | Revision | License |
| --- | --- | --- |
| `love2d/love` | `6eb8d54` (release 11.5) | zlib |

The source is fetched by the workflow; nothing from it is vendored here.

**Why 11.5 and not 12.0-dev.**  The I1 research pinned 12.0-dev
(`ad0304f`) with Megasource.  Building it on Linux exposed that Megasource's
Linux path is not self-contained (its libogg target never generates
`ogg/config_types.h`, and libmodplug's `stdafx.h` uses `uint8_t` without
including `<stdint.h>`), so the first prototype would have spent its effort
repairing third-party build glue.  LÖVE 11.5 is a released, reproducible tag
whose non-Megasource Linux build uses distribution SDL2 and the rest of the
system libraries - a far smaller surface.  LuaNC reports
`LUA_VERSION_NUM = 504`, so the engine's version branches select the modern
paths; the 5.1 API aliases in the SDK cover the engine's LuaJIT-era calls.
12.0 remains the medium-term target (SDL3, more 5.4 branches) once the
pipeline is proven.

## The patch set

`patches/0001-luanc-native.patch` is the complete change to LÖVE's source
(`0002-virtual-joystick.patch` adds the opt-in virtual joystick test hook,
because a CI machine has no gamepad; it is SDL's virtual device, never a
physical one):

1. `CMakeLists.txt`: build the SDK (`LUANC_SDK_DIR`) and let the engine link
   the `luanc` target instead of LuaJIT/Lua 5.1; add the generated AOT
   registry (`LUANC_AOT_SOURCE`) to the `love` executable.
2. `src/love.cpp`: call `lnc_aot_setup` after `require "love"` and mark the
   love table with `_aot_game`.
3. `src/common/runtime.cpp`: `luax_runwrapper` asks the AOT registry by
   filename before falling back to `luaL_loadbuffer`.
4. `src/modules/love/boot.lua`: the main-module checks accept the AOT
   registry instead of requiring `main.lua` on disk.

The patches are a documented diff, not a fork; `git apply` is the only step
the workflow performs on the LÖVE checkout.

## How the Lua side becomes native

`compiler/interop/tools/love_aot.lua` compiles LÖVE's embedded Lua snippets
(14 in 11.5) and the game's `.lua` modules with LuaNC, then emits one C file
with:

- `lnc_aot_open(S, name, out)`: resolves `script:<file>` and
  `game:<relative path>` to a native closure;
- `lnc_aot_push_named(L, name)`: the entry used by `luax_runwrapper`;
- `lnc_aot_setup(L)`: registers the game modules in `package.preload` and the
  safe Lua 5.1 conveniences (`unpack`); the patch marks `love._aot_game`.
- `lnc_aot_build_identity()`: the manifest name, engine version and commit,
  target, optimize level, compiler version and runtime signature.

A project is described by `love.project.lua` (format `luanc-love-project`
v1: entry point, modules, assets with their hashes, engine, target,
optimize).  The registry is byte-identical for the same manifest and engine,
which the CI script checks by generating it twice; `love/manifest_checks.sh`
checks the diagnostics for incomplete or irreproducible manifests.

The SDK's `luaL_loadbufferx`/`luaL_loadfilex` consult the registry through
`lnc_sdk_set_aot_open`.  A chunk that was not compiled ahead of time is
rejected with a strict-AOT diagnostic; there is no fallback to source or
bytecode.  The only exception is the explicit Native Dynamic mode, which this
build does not enable.

## The graphical test

`ci_love_native.sh` builds LÖVE against the SDK, runs the game under Xvfb with
Mesa llvmpipe, sends synthetic key events with xdotool, takes an independent
X11 screenshot, then checks the game's own state log (`run.log`: frames,
elapsed time, key events, ball/paddle positions) and its framebuffer capture
(`frame.png`, non-blank by unique-color count).  The game directory contains
assets only - no Lua source is available at run time.  `aot_smoke.sh` checks
the registry alone (every snippet resolves, an unknown chunk is rejected)
under ASan/UBSan with GC stress, and `audit_love_native.sh` checks the final
binary for VM symbols, bytecode and embedded game source.

## L2

`love_native_l2.sh` rebuilds the executable from the L2 manifest
(`examples/love_native2`) and drives the second game: images, quads, fonts,
canvas, shader, camera, audio effects and music, `love.physics` contacts,
keyboard, mouse, a window resize and a high score persisted between two runs.
The same game runs under conventional LÖVE as the reference (`BENCHMARKS.md`
records how the two are compared).  `package_love_native.sh` assembles the
distribution shapes (`PACKAGING.md`).

## Known limits

- The AOT registry is per state (constant pools belong to one state), so
  engine thread states can run the same compiled code; the thread APIs
  themselves are L3/L4 work.
- `love.thread` code loaded from strings, `luaL_loadstring` users and any
  other run-time compilation are rejected by contract.
- Continuations (`lua_pcallk` with a `KFunction`) run to completion without
  resumption; coroutine API states are now freed when their runtime state
  closes.
