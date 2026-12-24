# LÖVE Native (experimental, opt-in)

LÖVE Native runs a LÖVE game through real AOT compilation: the authentic
C++ LÖVE engine linked against the LuaNC SDK, the game's Lua compiled ahead
of time, and no interpreter, LuaJIT or bytecode in the running product. The
engine patch, the AOT registry and the packaging are the Interop agent's
implementation (`compiler/interop/` on its branch). This document is the
LuaMake side of the contract, and the part implemented here is the
front-end: discovery, manifest validation, engine/SDK detection, the module
graph and the target plan.

LÖVE is **explicit and experimental**: `set_framework("love")` (or, when the
CLI option lands, `--framework=love`). It is never auto-detected as the
default backend, and a LÖVE failure never blocks the conventional TermLib
alpha.

## Project description

```lua
-- xmake.lua
set_framework("love")
love_project {
  game = ".",                    -- main.lua, conf.lua and modules
  engine = "deps/love",          -- authentic LÖVE source (pinned commit)
  sdk = "compiler/interop",      -- LuaNC Native SDK tree
}
```

`love.project.lua` (format `luanc-love-project`, version 1) is the versioned
manifest next to the game: entry point, compiled modules, assets, engine
identity and target. The Interop tree's `tools/love_aot.lua` reads it; LuaMake
validates it.

## What `luamake love check` does

1. **Discovery** - `main.lua` must exist: `love: <dir> is not a LÖVE project
   (main.lua not found)`. `conf.lua` is recognized.
2. **Manifest** - the format and version are checked; a game without one
   uses the ad-hoc discovery form.
3. **Engine** - the authentic LÖVE tree must contain `src/love.cpp`
   (`love: engine source not found at <path>`); when it is a git checkout and
   the manifest pins `engine.love_commit`, a mismatch is an error.
4. **SDK** - the Interop tree must exist at the configured path
   (`love: LuaNC Native SDK not found at <path>`); it is not part of this
   branch.
5. **Module graph** - every `require` and `love.filesystem.load` of the game
   is resolved. A require is the relative path without extension; engine
   modules (`love.*`) and standard libraries are external. An unresolved
   require is an error with `file:line`, never silently deferred.
6. **Plan** - the target graph, in dependency order: `love_engine` ->
   `love_aot` -> `love_game` -> `love_assets` -> `love_package`.

`check` only validates.  `build` compiles the AOT registry with
`<sdk>/tools/love_aot.lua` and links the authentic engine through
`<sdk>/love/love_native_build.sh`; `run` executes the game from an
asset-only directory (no Lua source); `package` assembles the portable
distribution (executable, engine library, assets, licenses).  The same
subcommands are reached by `luamake build|run|package` in a project whose
`xmake.lua` calls `set_framework("love")`.  `luamake init --template
love-native [dir]` writes a starter project.

## Contract boundaries

| Concern | Owner |
| --- | --- |
| discovery, manifest schema, engine/SDK diagnostics, module graph, plan | LuaMake (implemented here, `luamake/love.lua`) |
| patched LÖVE engine against the SDK, native boot, AOT registry | Interop agent |
| asset archive, distribution layout, license notices | Interop agent's `PACKAGING.md`, LuaMake's package/install tasks |
| graphical runs, screenshots, LÖVE reference comparison | Interop CI (Xvfb + software OpenGL) |

Strict AOT (rejecting an uncompiled chunk at run time, dynamic thread code)
is enforced by the runtime, not by this front-end; the front-end reports the
statically visible part (an unresolved or uncompiled require).

## Tests

`tests/test_love.lua` covers the diagnostics, the engine pin, the module
graph (engine modules, uncompiled and missing requires, `love.filesystem.load`
edges), the plan and the `set_framework`/`love_project` DSL. Nothing there
builds an engine or opens a window.

## Coordination state (G13)

The Interop front (`feat/luanc-interop`) owns the engine patch, the AOT
registry and the LÖVE runtime; this branch now carries its front-end and
the native tools it calls.  The opt-in integration was: a consolidated,
green Interop checkpoint -> merge its `compiler/interop` tree -> make
`build`/`run`/`package` invoke the AOT tool -> verify against a real LÖVE
game.  That is done here (verified from an installed, relocated SDK with a
game project outside the repository), and the conventional alpha still does
not depend on LÖVE at all.

## Integration state (G14)

`luamake love check` also reports which Interop tools it finds under the SDK
(`tools/love_aot.lua`, `tools/love_native_cli.lua`, `tools/install_sdk.sh`,
`love/love_native_build.sh`, `love/package_love_native.sh`); the list is
`luamake/love.lua`'s `M.TOOLS` and `love.plan().tools`.

## Integration state (G14)

The Interop tree (`compiler/interop`) is integrated into this branch on the
accepted **DYNABI 6** runtime (`9ba5959`, merged `21b013f`), ported as one
migration: the compiler back-end hooks, the per-state AOT pools (D-016) and
the SDK live next to the current runtime, and the `luanc-interop` workflow
runs the native suite and the authentic LÖVE engine jobs (Linux x86-64 and
ARM64, Windows x86-64, macOS arm64, plus the LuaMake lifecycle job).
LuaMake runs the whole lifecycle: `init --template love-native`,
`love check|build|run|package` (also `build|run|package` with
`set_framework("love")`).

Independent validation status: the previous interop branch state (DYNABI 4)
is recorded in the integration ledger; this integrated tree awaits an
independent Quality Lab campaign.  The conventional alpha does not depend on
LÖVE at all.
