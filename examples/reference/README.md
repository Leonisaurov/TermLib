# Reference projects

Small, maintained projects that exercise the real toolchain:

| Project | Shape | What it demonstrates |
| --- | --- | --- |
| [`greeter/`](greeter/) | multi-module LuaMake project | library + binary + test targets, dependencies, config asset, incremental rebuild, deterministic package + relocation |
| [`tasks/`](tasks/) | TermLib TUI + CLI reference | library bundle + binary + tests, file persistence, headless TUI smoke, package/relocation, optional opt-in LuaNC backend (`--lua-backend=luanc`) via existing LuaMake manifest |
| `apps/notes/` | conventional TermLib app | TUI widgets, editor/markdown, config/plugin files, `luamake` launcher and native build |
| `apps/logviewer/`, `apps/dbexplorer/` | larger TermLib apps | module packages under the app directory, headless app tests (`tests/test_logviewer_app.lua`, `tests/test_dbexplorer_app.lua`), PTY/installed-prefix scenarios |
| `compiler/interop/examples/love_native2/` | Native LÖVE desktop game | LuaNC AOT game modules, assets, physics/audio/shader, `love.project.lua`, LuaMake `love` lifecycle (experimental, opt-in; engine build in CI) |
| `examples/repository/` | package-manager demo | local/HTTP repositories, lockfiles, native packages, extensions |

The reference projects run with a plain Lua interpreter (`tasks` uses
TermLib from the checkout or `TERMLIB_SRC`); the Native LÖVE example
requires the patched LÖVE engine and SDK (`docs/love-native.md`). Native
TermLib binaries are built from the same app sources by `tools/native_apps.lua`
and shipped by `tools/dist.lua native`.
