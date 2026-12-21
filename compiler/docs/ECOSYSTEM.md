# LuaNC in the TermLib ecosystem (experimental)

LuaNC is the Lua toolchain of the TermLib ecosystem; LuaMake is the build
system.  This page records the integration contract and what has actually
been verified.  Nothing here is a stable interface yet.

## Roles

- **LuaMake** drives builds: it evaluates `xmake.lua`, resolves the target
  graph and compiles C/C++ targets with `CC`.  For Lua targets it runs
  `LUA` as an interpreter.  It is validated separately in
  `compiler/tests/run_luamake_tests.lua` (a natively compiled LuaMake
  compared with the reference on PUC Lua).
- **LuaNC** compiles Lua to C and can act as the Lua toolchain: `compile`,
  `build` (manifest), `run` (compile, cache and execute) and `dist`.

## Contract with LuaMake (Lua targets)

Select LuaNC instead of an interpreter by pointing LuaMake's `LUA`
variable at a command that accepts `<file> [args...]`:

| Goal | `LUA` value |
| --- | --- |
| strict compilation | `luanc run` |
| dynamic compilation (load at run time) | `luanc run --aot=dynamic` |
| optimization level | `luanc run -O2` (or `-O0`/`-O1`) |
| extra module roots | add `--root <dir>` |

`luanc run` compiles the file with the artifact cache, executes it with
`arg[0]` set to the script path (like `lua script.lua`), forwards every
argument after the file and returns the program's exit code - so a test
target's failure is LuaMake's failure.  The compiled artifact lives in
`$TMPDIR` and is cached by content in the LuaNC cache.

For C targets LuaNC is not involved: LuaMake compiles them with `CC`
(use `CC` for the target toolchain, e.g. an NDK clang).

Other tools that participate:

- **Project compilation**: `luanc build <manifest>` (the CLI must be in
  `dynamic` mode to evaluate manifests; the distribution CLI is).
- **Distribution of executables**: `luanc compile` / `luanc build`.
- **Cache management**: `~/.cache/luanc` (artifact cache) and the private
  dynamic cache (`$XDG_CACHE_HOME/luanc/dynamic`); both are
  content-addressed and safe to remove.
- **Diagnostics**: `file:line:col: stage: message` on stderr, exit 1.
- **Target toolchains**: `CC` for the C backend, `LUANC_RUNNER` to execute
  produced binaries through an emulator.

## TermLib applications

Every application in this checkout was compiled with a generated manifest
(roots `src` plus the application directory, all `termlib.*` modules listed
so the library's dynamic `require` resolves through `package.loaded`):

```sh
lua5.4 compiler/tools/luanc.lua build try_<app>.luanc.lua
```

| Application | Source | Result |
| --- | --- | --- |
| Notes | `apps/notes/main.lua` | compiles |
| DB Explorer | `apps/dbexplorer/main.lua` | compiles |
| Log Viewer | `apps/logviewer/main.lua` | compiles |
| Files | `examples/filemanager.lua` | compiles |
| Monitor | `examples/dashboard.lua` | compiles |
| Studio | `studio/main.lua` | compiles (output must not be named `studio`: it is a directory) |

Compiled means the artifact was produced.  Execution is checked in a real
PTY by `compiler/tests/pty_apps.py` (start, render, quit key, clean exit,
terminal restored); the same harness runs the reference app on PUC Lua:

| Application | Compiled | Started in a PTY | Functional |
| --- | --- | --- | --- |
| Notes | yes | yes (native renders the same screen as the reference) | no: the native app does not react to the quit key after the first timed-out stdin read (`read(1)` returns nil, then the loop no longer processes input); under investigation |
| Files, Monitor, DB Explorer, Log Viewer, Studio | yes | not yet | not yet |

The Notes finding is real and reproducible:
`NOTES_DIR=<dir> python3 compiler/tests/pty_apps.py --quit ctrl+q --expect Notes -- ./notes`
renders the whole UI and then hangs, while the same harness with
`lua5.4 apps/notes/main.lua` exits cleanly.

Blockers that were found and what they needed:

- `termlib/init.lua` builds widget requires dynamically
  (`require("termlib.widgets." .. name)`): strict mode needs a manifest
  listing the modules, or `--aot=dynamic`.
- Applications mix their own modules with `src/`: one module root was not
  enough, so manifests gained a `roots` list (G5).
- `termlib/wcwidth.lua` and `termlib/unicode_tables.lua` exhausted the IR
  slot limit with large table constructors: the lowerer now flushes
  positional fields in batches of 50 like the reference (G5, L-037).
