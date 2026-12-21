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

## Implemented in LuaMake (G10)

The contract above is implemented as an explicit, opt-in backend:

```sh
lua bin/luamake --lua-backend=luanc --luanc=/path/to/luanc run app
lua bin/luamake --lua-backend=luanc --luanc-opt=2 --luanc-aot=dynamic run app
```

- `--lua-backend=lua|luajit|luanc` (default `lua`: the interpreter running
  LuaMake). `luajit` resolves `luajit` on `PATH`. `luanc` is never selected
  implicitly.
- `--luanc[=PATH]`: the compiler, defaulting to `$LUANC` and then `luanc` on
  `PATH`. A missing compiler is an error naming `--luanc`/`LUANC`, not a
  silent fallback.
- `--luanc-opt=N` (`0`, `1`, `2`), `--luanc-aot=strict|dynamic` and
  `--luanc-root=DIR` (default: the project root).
- A target can override the backend with `set_lua_backend("luanc")`.
- The compiler is invoked as an argv list (`{luanc, "run", "-O2", "--root",
  dir, file, args...}`), never as one path string; every token is quoted when
  the command is rendered. In dynamic mode the compiler's directory is put on
  `PATH` for the child, because the runtime compiles chunks with the same
  compiler.
- The version probe (`luanc --version`) is the compiler identity; it is
  path-free, so the same compiler installed elsewhere has the same identity.
- Diagnostics keep LuaNC's `file:line:col: stage: message` shape on stderr
  and a non-zero exit; LuaMake propagates the exit code.

Notes from a real run: a generated Lua launcher calls `dofile`, so running it
through LuaNC needs `--luanc-aot=dynamic`; strict mode is for entries whose
require graph is statically resolvable. The launcher no longer assumes
`package.path` exists (LuaNC strict mode has no search path), and the
dynamic cache is content-addressed by LuaNC itself.

### Verified in G10 (`tools/g10_native_contract.lua`)

The tool builds the LuaNC CLI and LuaMake natively with the sources of this
checkout, then runs `tests/luanc_contract.lua` unchanged through four launch
mechanisms:

| Run | Result |
| --- | --- |
| conventional `lua bin/luamake` | 22/22 |
| native LuaMake | 20/22 |
| native LuaMake with `--lua-backend=luanc` | **22/22** |
| native LuaMake, every Lua interpreter masked | 20/22 |

The two failures of the plain native run are the same check: a package app
whose launcher calls `require` at run time. LuaNC's runtime deliberately has
no `package.path` search (L-007), so a dynamic `require` cannot find a module
that was not compiled in; with the LuaNC backend the manifest resolves the
same require graph statically and the check passes. The masked run proves
that nothing else invoked a Lua interpreter: the remaining gap is the
runtime's documented search-path limitation, not a hidden dependency.

Two integration bugs were found and fixed on this branch: the dynamic
loader rewrote a shebang as `-#!` (invalid Lua; now a same-length comment),
and a native LuaMake had no way to run a Lua subprocess (the install driver,
a launcher) without an interpreter - it now re-executes itself with
`--run-script`, which is a structured argv entry, not an opaque path.



`src/` (TermLib), `studio/`, `shared/` and `luamake/`, at the G9 tree.

| Area | Where | Native-compilation reading |
| --- | --- | --- |
| Dynamic code generation | `luamake/build.lua` `string.dump` (generator hash) | Soft: only the hash of a generator callback for cache invalidation; `pcall` falls back to `"unhashable"` when unavailable |
| Serialized data | `luamake/evaluator.lua:load_data` only: `luamake/cache.lua:69`, `luamake/package.lua:130,284,755` (index, lockfile, install result), `luamake/pkg_install_driver.lua:46` | Runtime `load` of a text chunk in an empty environment. The data can never call a library; a native runtime needs `load(string, mode, env)` only for these files |
| User scripts | `luamake/evaluator.lua:load_script`: `luamake/project.lua:149,196` (xmake.lua, modules), `luamake/package.lua:62`, `luamake/pkgdef.lua:266` | Runtime by design: a build tool executes user `xmake.lua`/package scripts. This is exactly what the dynamic backend of LuaNC is for; it cannot be resolved statically |
| Syntax checks | `luamake/evaluator.lua:check`: `luamake/build.lua:864`, `luamake/tasks.lua:164` | Parse only (the chunk is never run): compilation, no runtime needed |
| Sandboxing | `setfenv` on 5.1 (`luamake/evaluator.lua`, `luamake/project.lua`, `luamake/package.lua`, `luamake/pkgdef.lua`, `studio/settings.lua:24`), `load(..., env)` on 5.2+ | Soft: both paths already exist; a native runtime must implement `_ENV` (5.2+ semantics) |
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

- The generated bundle registers its modules in the standard
  `package.preload` table and runs the entry loader directly (the result is
  stored in `package.loaded` exactly as `require` would). The canonical shape
  is what static analyzers and native compilers understand; running the
  loader directly instead of `require(entry)` avoids the require loop that
  Lua 5.1-5.3 and LuaJIT detect when the bundle is itself loaded as the entry.
- One loading interface: `luamake/evaluator.lua` is now the only place that
  turns Lua text into a value, and it separates the two trust models:
  `load_data` for serialized tables (build cache, lockfile, repository index,
  install results: a text chunk in an empty environment that can never call a
  library) and `load_script` for user build scripts (executable by design,
  sandboxed). A native LuaMake replaces this module's implementation and
  keeps `load_script` on LuaNC's dynamic backend.
- `tests/test_evaluator.lua` is the functional contract for that interface
  (data cannot execute code, scripts see only their sandbox, syntax checks do
  not run the file); it runs on every interpreter of the matrix and can be
  reused by the LuaNC agent as-is.
- `tests/luanc_contract.lua` is the end-to-end contract for the build tool
  itself: 22 checks through the real CLI covering xmake.lua loading with
  `includes` and hooks, build, run, test, install and uninstall in a clean
  prefix, packages, transitive dependency resolution, and incremental
  builds. It needs no LuaNC to run, so the same file is the before/after
  comparison for a backend change:
  `lua tests/luanc_contract.lua` (any interpreter of the matrix).

Nothing was specialized for a compiler that does not exist yet: both changes
are how a standard Lua bundler and a standard build tool behave.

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
