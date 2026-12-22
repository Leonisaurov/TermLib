# LuaMake contract for LOVE Native projects (I2.10, updated in I5)

Status: implemented.  The LuaMake side (discovery, manifest, module graph,
plan, `init`/`build`/`run`/`package` orchestration) lives in
`luamake/love.lua` and `luamake/love_task.lua`, and the native tools it
calls are in this tree (`tools/love_aot.lua`, `love/love_native_build.sh`,
`love/package_love_native.sh`).  LÖVE stays explicit and experimental:
nothing changes for a project that does not call `set_framework("love")`.

| Piece | Where |
| --- | --- |
| project manifest (entry, modules, assets, engine, target, optimize) | `examples/love_native2/love.project.lua`, read by `tools/love_aot.lua` |
| deterministic AOT registry | `tools/love_aot.lua` (byte-identical for the same input; CI compares two runs) |
| authentic engine build against the SDK | `love/ci_love_native.sh`, `love/patches/0001-luanc-native.patch` |
| graphical game runs (L1, L2) and the conventional reference | `love/ci_love_native.sh`, `love/love_native_l2.sh` |
| distribution assembly | `love/package_love_native.sh` (`PACKAGING.md`) |

This document extends the existing LuaNC backend contract (`docs/luanc.md`)
with the one thing LÖVE adds: a native engine, embedded Lua snippets and a
game asset tree.

## User experience

```sh
# Discover a LÖVE project (main.lua / conf.lua at the root) and build it.
luamake love build

# The same through a project file, so the settings are reviewable.
luamake build            # xmake.lua with set_framework("love")
luamake love run --renderers opengl
luamake love package --platform linux-x86_64
```

Rules, inherited from the LuaNC contract:

- LÖVE is explicit: `set_framework("love")` or `--framework=love`.  It is
  never auto-detected as the default backend.
- Without LÖVE, every existing target keeps working unchanged.
- A missing engine source, SDK or toolchain is a clear diagnostic naming
  the missing path, never a silent fallback to the interpreter.

## Project description

```lua
-- xmake.lua
set_framework("love")             -- selects the LÖVE native rules

love_project {
  game = ".",                     -- main.lua, conf.lua and modules
  engine = "deps/love",            -- authentic LÖVE source (pinned commit)
  megasource = "deps/megasource",  -- or a prebuilt liblove
  luanc = "luanc",                -- the compiler CLI on PATH
  sdk = "compiler/interop",        -- LuaNC Native SDK
  identity = "marbles",
  assets = { "assets" },          -- packaged as data, never as Lua
  modules = {                     -- conf.lua style module selection
    physics = false, thread = false,
  },
}
```

Every path is resolved against the project directory, like the existing
manifest roots.  Pins are recorded by the lockfile, so a build is
reproducible: LÖVE commit, Megasource commit, LuaNC version and target
triple are part of the action identity.

## Target graph

| Target | Kind | Produced by |
| --- | --- | --- |
| `love_engine` | static/shared library | Megasource + LÖVE CMake, patched with `compiler/interop/love/patches` |
| `love_aot` | native object | `tools/love_aot.lua`: engine snippets + every game module |
| `love_game` | executable | links `love_engine` + `love_aot` + the LuaNC SDK |
| `love_assets` | data archive | zipped game directory without Lua sources |
| `love_package` | distribution | `love_game` + `love_assets` + license files |

The executable is the same product as `compiler/interop/love/` produces in
CI; LuaMake only orchestrates it.

## Compilation rules

1. **Discovery** - a directory is a LÖVE game when `main.lua` exists (or an
   explicit `game` path is given).  `conf.lua` is compiled as the `conf`
   module when present.
2. **Module graph** - every `.lua` file under `game` is compiled; `require`
   names are the relative path without extension (`lib/foo.lua` is
   `lib.foo`).  Unresolved requires are reported by LuaNC, never silently
   deferred, unless they name an engine module (`love.*`) or a standard
   library.
3. **Engine snippets** - the embedded snippets of the pinned LÖVE version
   (14 in 11.5) are read from the LÖVE tree, so a version change is visible
   as a diff in the generated registry.  The manifest declares the engine
   version and the commit; the tool rejects a mismatch with the tree.
4. **Strict AOT** - `love.filesystem.load` of an uncompiled chunk, thread
   code created from strings and any other run-time compilation are
   rejected with `file:line:column: message`.  Native Dynamic is an explicit
   `set_mode("dynamic")`, never a fallback.
5. **Assets** - images, fonts, audio and data are copied into the asset
   archive.  Lua sources are never packaged; the AOT registry replaces them.
6. **Caching** - the object cache identity includes the LuaNC identity, the
   LÖVE and Megasource commits, the SDK sources, the game sources and the
   target triple.  A header change invalidates the dependent objects.
7. **Linking** - static where the platform allows it (`liblove.a` + the SDK
   static library); in LÖVE 11.5 SDL2 and OpenAL stay shared on Linux,
   bundled as frameworks/DLLs on macOS/Windows.  The package records which
   libraries are dynamic for each platform (`PACKAGING.md`).
8. **Distribution** - the existing `package`/`install` tasks lay out:
   `bin/love-game`, the shared libraries the platform requires, the asset
   archive, and `LICENSES/` with LÖVE's zlib license and every bundled
   dependency's notice.

## Diagnostics

| Situation | Message (non-zero exit) |
| --- | --- |
| no `main.lua` | `love: <dir> is not a LÖVE project (main.lua not found)` |
| engine missing | `love: engine source not found at <path>` |
| uncompiled chunk | `main.lua:12: love.filesystem.load('mod.lua'): not compiled ahead of time (strict AOT)` |
| dynamic thread code | `main.lua:20: love.thread.newThread(source): run-time compilation is disabled in strict AOT` |
| unsupported module | `love: module 'video' is not available in this build` |

## What a build needs, and what the artifact needs

Three different requirements, kept apart on purpose:

- **Building the SDK** (bootstrap): a Lua host to run the build driver
  (`lua5.4` or `lua`; the scripts use `$LUA` or the interpreter that runs
  them), plus a C toolchain.
- **Building an external project against the SDK**: the same Lua host and C
  toolchain, the SDK prefix (`LUANC_INTEROP_DIR`, `LUANC_RUNTIME_DIR`), and
  nothing from the repository - `tests/run_install_tests.lua` proves it by
  building a copied project against an installed, then moved, prefix.
- **Running the produced artifact**: nothing.  No Lua interpreter, no LuaJIT,
  no bytecode: `love/audit_love_native.sh` checks the executable and the
  engine library for VM symbols, bytecode signatures and embedded game
  source.  A dynamic build (Native Dynamic) is the only one that needs the
  compiler at run time, and only for the chunks it compiles.

## The tools that exist today

- `tools/love_native_cli.lua init <dir> [--name N]` writes a complete
  project: `love.project.lua`, a playable starter game, a thread body and a
  README.
- `tools/love_native_cli.lua check <manifest> --love <love-src>` validates the
  manifest and proves the registry is byte-identical across two generations.
- `tools/love_native_cli.lua registry <manifest> --love <love-src> --out f.c`
  generates the AOT registry the engine is built with.
- `love/love_native_corpus.sh <engine> <love-src> <build> <work> <game-dir>`
  builds and runs an unmodified external game (the pinned corpus in
  `corpus/README.md`) and reports window, capture, quit, exit status and
  whether any run-time compilation was attempted.
- `love/package_love_native.sh system|portable ...` assembles the
  distribution (`PACKAGING.md`).
- `tools/install_sdk.sh <prefix>` installs a relocatable SDK prefix whose
  `VERSION` file declares the SDK and ABI versions; a project builds against
  it with `LUANC_RUNTIME_DIR`/`LUANC_INTEROP_DIR`.  The prefix carries the
  compiler library the tools drive (`share/luanc/src`), the runtime and the
  SDK's `CMakeLists.txt`, so an installed and moved prefix builds a game.
- `love/love_native_build.sh <love-src> <build> <registry.c> <sdk> [jobs]`
  links the authentic engine against the SDK; the CI test and
  `luamake love build` share it.

The `luamake init/build/run/package` surface is implemented by LuaMake
(`luamake/love.lua`, `luamake/love_task.lua`) and calls the tools above:

```sh
luamake init --template love-native my-game   # xmake.lua, manifest, starter
cd my-game
luamake build      # AOT registry + authentic engine
luamake run        # asset-only game directory, no Lua source
luamake package    # portable distribution
luamake love check # validate without building
```

## Work split

- LuaNC Interop owns: the SDK, the patched LÖVE build, the AOT registry
  tool, the minimal game and the CI evidence (`compiler/interop/love/`).
- LuaMake owns: the target rules, the manifest fields, the asset/package
  tasks and the integration tests (`tests/luanc_contract.lua` style).  The
  manifest schema above is the one `tools/love_aot.lua` already validates;
  the LÖVE rules should read it instead of inventing a second format.
- The main agent decides the user-facing names; the table above is a
  proposal.

## Acceptance

The integration is done when, on a clean machine:

1. `luamake love build` produces an executable;
2. it runs the example game with no Lua source in the asset tree;
3. `luamake love package` produces a portable archive;
4. the same project still runs under conventional `love`, unchanged;
5. a deliberately uncompiled module fails with the diagnostic above.

Verified locally with an installed SDK moved to another directory and a
game project outside the repository: 1-4 (the starter renders, Escape exits
0, the package has `run.sh`, the engine library and its bundled
dependencies).  5 is the strict-AOT check of the CI run ("strict AOT:
love.filesystem.load of an uncompiled module rejected"), plus
`love_native_corpus.sh`'s run-time-compilation audit.  The engine build in
CI is the same `love_native_build.sh`.
