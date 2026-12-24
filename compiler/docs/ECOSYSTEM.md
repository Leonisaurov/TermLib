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

| Application | Source | Compiled | Functional (PTY) |
| --- | --- | --- | --- |
| Notes | `apps/notes/main.lua` | yes | yes |
| DB Explorer | `apps/dbexplorer/main.lua` | yes | yes |
| Log Viewer | `apps/logviewer/main.lua` | yes | yes |
| Files | `examples/filemanager.lua` | yes | yes |
| Monitor | `examples/dashboard.lua` | yes | yes |
| Studio | `studio/main.lua` | yes | yes (E2E tour; load-sensitive on shared runners) |

`compiler/tests/build_apps.py` builds them (manifests with the `src` root and
each application directory; the `termlib.*` modules are registered so the
library's dynamic `require("termlib.widgets." .. name)` resolves).
`compiler/tests/pty_apps.py` then drives each application twice - through
the reference interpreter and as the LuaNC executable - and requires the
same facts from both: the start screen, keys sent after several expired
terminal reads, a resize that must not wedge the app, the quit key, exit
code 0, the original termios attributes and no surviving process.  Notes
also saves a note and finds it when reopened; Log Viewer and DB Explorer
report a missing file as a controlled error.  Studio's complete end-to-end
tour (`tests/studio_e2e.py`) runs against the native binary through
`STUDIO_CMD`: it has completed 18/18 natively, but it is a long chain of
timed stages against a live editor and stays load-sensitive on shared
runners (the reference tour is flaky there too), so the CI step is
diagnostic with one retry and the six-app scenarios are the gate.

The native column is the CI job `termlib-apps` (Linux); the scenarios also
pass under the reference interpreter alone (`--reference`), which is the
oracle.  Compiled, executed on a physical device and executed under an
emulator remain three different claims (see the platform matrix).

Blockers that were found and what they needed:

- `termlib/init.lua` builds widget requires dynamically
  (`require("termlib.widgets." .. name)`): strict mode needs a manifest
  listing the modules, or `--aot=dynamic`.
- Applications mix their own modules with `src/`: one module root was not
  enough, so manifests gained a `roots` list (G5).
- `termlib/wcwidth.lua` and `termlib/unicode_tables.lua` exhausted the IR
  slot limit with large table constructors: the lowerer now flushes
  positional fields in batches of 50 like the reference (G5, L-037).
