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

`check` only validates. `build`, `run` and `package` validate first and then
report that they need the Interop tree's native engine and AOT registry,
which are experimental and not integrated here: they never pretend to have
built something. The plan names the AOT tool (`<sdk>/tools/love_aot.lua`) so
the integration point is explicit.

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
edges), the plan, the Interop toolchain report and the
`set_framework`/`love_project` DSL. Nothing there builds an engine or opens a
window.

`luamake love check` also reports which Interop tools it finds under the SDK
(`tools/love_aot.lua`, `tools/love_native_cli.lua`, `tools/install_sdk.sh`,
`love/love_native_build.sh`, `love/package_love_native.sh`); the list is
`luamake/love.lua`'s `M.TOOLS`. The tools are only named and checked for
presence; LuaMake never reimplements them.

## Coordination state (G14)

The Interop front (`feat/luanc-interop`) owns the engine patch, the AOT
registry and the LÖVE runtime. At Q9 the lab recorded Interop at its last
independently approved own-scope checkpoint `9e300d8`; the candidate `610c40a`
had red mandatory CI (`luanc-interop` 51435812952, `matrix` 51435813002), so
Q9 marked it **NO VERIFICADO**. The current branch reports I5 checkpoint
`9c682b9` (docs tip `aa0bc24`) with owner CI run 51511073378 green (11/11
jobs, including functional L1-L3); this is owner CI, **not** independent
acceptance, and the compiler subtree is still **DYNABI 4** (`luanc-dynamic-4`
in `emit.lua` and `luanc_rt.c`). Interop `9c682b9` therefore meets campaign
trigger 2 for focused independent validation (Q9 is closed; no active Q10
campaign). The integrated compiler is now **DYNABI 6** (`9ba5959` merged as
`21b013f`, integration product `5dfe2e7`; independent Quality Lab verdict
pending/unavailable). Q9's independently tested product was `2c4f2f8`
(compiler subtree `d560842` based on `ab920b2`, **DYNABI 4**), not the
independent LuaNC branch `b29a86f`/`8c9ed1e` (**DYNABI 5**) and not the later
DYNABI 6 checkpoint. So nothing is merged here: importing Interop as-is would
put a second, older runtime in the tree.

What is ready on this side: `luamake love check` validates the Interop
branch's real manifests (`love_native`, `love_native2`, `love_native3`,
extracted read-only with `git archive`) and reports `interop tools: 5/5
found` against its SDK tree. The opt-in integration sequence stays: a
consolidated, green Interop checkpoint rebased onto the **DYNABI 6** runtime
(`9ba5959`/`21b013f`) -> merge its `compiler/interop` tree -> make
`build`/`run`/`package` invoke its tools (`tools/love_aot.lua`,
`love/love_native_build.sh`, `love/package_love_native.sh`) -> verify with a
real LÖVE game (init from the `love-native` template or an existing game,
compile with LuaNC, link the authentic engine, run from its own distribution
directory, package assets). Until then this branch imports none of the
Interop runtime, and the conventional alpha does not depend on LÖVE at all.
