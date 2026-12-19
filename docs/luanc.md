# LuaNC integration (TermLib side)

Status: **experimental, independent, never required.** Lua Native Compiler
(LuaNC) is developed on its own branch (`feat/lua-native-compiler`) and its
own worktree; nothing in this document integrates an unfinished compiler into
`main`, and TermLib keeps Lua and LuaJIT as the only required runtimes. This
page is the contract TermLib and LuaMake offer to the compiler agent, plus an
honest inventory of what in this repository would block native compilation
today.

## Modes and selection

| Mode | Status | How it is chosen |
| --- | --- | --- |
| PUC Lua 5.1-5.5 | required, supported | the interpreter that runs `bin/luamake` |
| LuaJIT | required, supported | same |
| LuaNC | optional, experimental | explicit only: `--lua-backend=luanc` or `LUAMAKE_LUA_BACKEND=luanc` |

Rules for the future integration:

- Never auto-detect LuaNC as the default, even when it is installed.
- If the backend is requested and LuaNC is missing, fail with a clear
  diagnostic that names the install path, or fall back only when the user
  asked for a fallback (`--lua-backend=luanc,fallback`).
- Every existing mode keeps working unchanged; the compiler is one more
  backend, not a replacement.

## LuaMake toolchain contract

The shape LuaNC can rely on (to be implemented in LuaMake when the compiler is
ready; the names are the contract, not shipped flags):

| Concern | Contract |
| --- | --- |
| Detection | `luanc` on `PATH`, or `LUANC`/`--luanc=PATH`; a `--version` probe is recorded in the build signature |
| Backend selection | `--lua-backend=lua|luajit|luanc` per invocation; per-target override through the target DSL |
| Native compilation | Lua source files of a target are compiled by LuaNC instead of being bundled/interpreted |
| Optimization | pass-through `--luanc-opt=<level>` plus the existing `set_optimize()` mapping; the level is part of the action identity |
| Cross-compilation | LuaMake resolves the target triple (existing toolchain module) and passes it to LuaNC; the compiler decides what it supports |
| Module graph | LuaMake already knows every file of a target and its `add_deps` order; it hands LuaNC a manifest in dependency order, and LuaNC reports unresolved `require`s |
| Cache | the object-cache identity includes the LuaNC identity (path-free: version + target), its flags and every input module hash; a LuaNC change invalidates like any compiler change |
| Linking | LuaNC emits objects or an executable per its contract; LuaMake links with the configured toolchain when objects are emitted |
| Static assets | bundle targets are plain Lua text (`package.preload` tables) and remain embeddable as data |
| Diagnostics | `file:line:column: message` on stderr and a non-zero exit; LuaMake parses them like compiler diagnostics |
| Distribution | executables produced through the existing `package`/`install` tasks with the same prefix layout |

## Audit: what TermLib and LuaMake use from the Lua runtime

`src/` (TermLib), `studio/`, `shared/` and `luamake/`, at the G9 tree.

| Area | Where | Native-compilation reading |
| --- | --- | --- |
| Dynamic code generation | `luamake/build.lua:1039` `string.dump` | Soft: only the hash of a generator callback for cache invalidation; `pcall` falls back to `"unhashable"` when unavailable |
| `load`/`loadstring` of data | `luamake/cache.lua:70`, `luamake/package.lua:136,296,771`, `luamake/pkgdef.lua:267` | Soft: cached tables and lockfiles are stored as Lua chunks; a data-only format (JSON) would remove the dependency, but the compiler only needs `load` at runtime |
| `loadfile` of user build scripts | `luamake/project.lua:133`, `luamake/build.lua:864`, `luamake/tasks.lua:164`, `luamake/package.lua:63`, `luamake/pkgdef.lua:267` | Runtime by design: a build tool executes user `xmake.lua`/package scripts. A native LuaMake must embed a Lua-compatible loader or spawn an interpreter; this is not something the compiler can resolve statically |
| Sandboxing | `setfenv` on 5.1 (`luamake/project.lua:148,200`, `luamake/package.lua:62`, `luamake/pkgdef.lua:266`, `studio/settings.lua:24`), `load(..., env)` on 5.2+ | Soft: both paths already exist; a native runtime must implement `_ENV` (5.2+ semantics) |
| Introspection | `luamake/package.lua:27` `debug.getinfo(1, "S").source` | Soft: used once to locate the module directory; injectable from `arg[0]` or a generated constant |
| Coroutines | none in `src/`, `shared/`, `studio/` or `luamake/` (the scheduler uses real OS processes; comments at `luamake/scheduler.lua:4` and `luamake/build.lua:6` say so) | No dependency: TermLib's own code does not need coroutine support |
| Processes | `io.popen`/`os.execute`: `src/termlib/terminal.lua` (stty), `src/termlib/util.lua`, `src/termlib/async.lua`, `src/termlib/lsp.lua`, `shared/process.lua`, `luamake/build.lua`, `luamake/lock.lua`, `studio/settings.lua` | Runtime externals: a native build keeps the same shell tools, no FFI |
| `os.exit` | `luamake/cli.lua`, `luamake/log.lua`, `luamake/pkg_install_driver.lua` | Runtime: the process exits with a code |
| Interpreter discovery | `luamake/util.lua:238-244` (`arg[-1]`), `studio/app.lua:508`, `bin/luamake:15`, `studio/main.lua:39` | Runtime: a native executable has no `arg[-1]`; the fallbacks (`$LUA`, `PATH`) already apply |
| LuaJIT-only APIs (`jit`, `ffi`) | none | Nothing to port |

TermLib core (`src/`) needs only the standard language and libraries: no
`load`, no `string.dump`, no `setfenv` (only Studio's settings loader uses it),
no `debug`, no coroutines.

## General improvements made for native compilation

- The generated bundle now registers its modules in the standard
  `package.preload` table and loads the entry with the standard `require`
  (previously a custom `__require`/`__modules` loader). The canonical shape is
  what static analyzers and native compilers understand; behaviour is
  unchanged (the bundle tests assert submodule requires after the entry
  loads).

Nothing was specialized for a compiler that does not exist yet: the change
above is how every standard Lua bundler works.

## Bionic CI reuse

The Termux/Bionic validation is CI-only (QEMU never runs on the development
host). The reusable piece is the `arm64-bionic` job in
`.github/workflows/matrix.yml`: `termux/termux-docker:aarch64` under a
registered binfmt, with the checkout copied into the container's writable
home. The LuaNC agent can copy that job shape for its own workflow without
touching this repository's configuration.

## What LuaNC must provide (summary for the compiler agent)

For LuaMake: `load`/`loadfile` (user scripts and cached data), `_ENV`
sandboxing, `string.dump` optional (hash fallback), `debug.getinfo` optional,
process and file I/O, the full string/table/math library, and `os.exit`.

For TermLib and Studio: the standard library as used above, plus `utf8` and
the pattern library (Unicode handling in TermLib is pure Lua over byte
strings; no coroutines, no `load`, no `debug`).
