# Distribution

## Layout

luamake produces three kinds of artifacts (see [luamake.md](luamake.md)):

```
build/lib/termlib.lua        bundle: the library as one file
build/bin/<example>          executable launchers (hello, demo, todo,
                             filemanager, dashboard, studio)
```

## Install / uninstall

```sh
lua bin/luamake install [PREFIX]     # default ~/.local
lua bin/luamake uninstall [PREFIX]
```

`install` builds the default targets and copies each output under the prefix
with the `build/` prefix stripped (`build/bin/x` → `PREFIX/bin/x`,
`build/lib/termlib.lua` → `PREFIX/lib/termlib.lua`); binaries get the
executable bit. `uninstall` removes exactly those artifacts (verified in this
session: `install` then `uninstall` leaves 0 files).

Requires: `lua` on `PATH`, plus the system tools in
[dependencies.md](dependencies.md).

## Standalone archive

```sh
lua bin/luamake package   # build/termlib-<version>.tar.gz
```

The archive contains `xmake.lua`, `README.md`, `LICENSE`, `src/`, `examples/`,
`docs/`, `tests/`, `luamake/`, `bin/`, `shared/`, `studio/`, `tools/` and
`benchmarks/`. Unpack it and run `lua bin/luamake build` (no external package
manager involved).

The baseline checkpoints (`checkpoints/*.tar.gz`) are intentionally not part
of a distribution.

## CLI manual

```
luamake [options] [task] [targets...]

tasks: build (default), run, test, check, clean, install, uninstall,
       package, pkg <list|install|remove|update|clean>, list, graph,
       version, help

options:
  -P, --project DIR   project directory containing xmake.lua
  -v, --verbose       verbose output
  -F, --force         rebuild even when up to date
  -n, --dry-run       print what would be done
  -j N                parallel build processes
  -k, --keep-going    continue independent targets after a failure
  -m, --mode NAME     build mode (debug/release/...)
  --key=value         project option
  --offline           no network for package resolution
  --prefer-system     use an installed system package before building it
  --repo URL          extra package repository
  --dot               graph as Graphviz DOT
  -h, --help          usage
```

## LuaRocks

TermLib is a pure-Lua library, so it packages as a LuaRocks rock without C
compilation. The rockspec is generated from the source tree:

```sh
lua tools/gen_rockspec.lua 0.3.0     # writes termlib-0.3.0-1.rockspec
```

Verified in generation 6 (`acd375a` tree, isolated tree under
`build/rocks-verify`):

```sh
luarocks --tree $PWD/build/rocks-verify --lua-version 5.4 make termlib-0.3.0-1.rockspec
LUA_PATH="$PWD/build/rocks-verify/share/lua/5.4/?.lua;$PWD/build/rocks-verify/share/lua/5.4/?/init.lua;;" \
  lua5.4 -e 'local tui = require("termlib"); print(tui.version, type(tui.commands), type(tui.inspect))'
luarocks --tree $PWD/build/rocks-verify --lua-version 5.4 remove termlib
```

The rock loads (including `document.indexed`, `commands` and `inspect`) and
uninstalls cleanly. The generation-6 SDK modules were missing from the
rockspec until this relay; `tools/gen_rockspec.lua` regenerates the list from
the source tree (49 modules). No repository is modified or published.
LuaRocks covers TermLib only; luamake is distributed through `install`/the
archive instead.

## Candidate verification (generation 6, final relay)

The standalone archive was produced with `bin/luamake package` at
`acd375a`, unpacked into `~/Develop/.tmp/dist-final` and used as the only
source:

- `bin/luamake build` built the bundle, the tests and Studio;
- `lua5.4 tests/run.lua` -> 390 passed, 0 failed, 0 skipped;
- `bin/luamake install <prefix>` installed into an isolated prefix,
  `require("termlib")` loaded from it in an unrelated directory
  (`document.indexed`, `commands` and `inspect` present), and
  `bin/luamake uninstall <prefix>` left 0 files;
- the 49-module rockspec was regenerated from the tree (identical output),
  installed into an isolated LuaRocks tree, loaded from an unrelated
  directory and removed; only LuaRocks' own manifest remains.

## Name conflict: `luamake`

An existing open-source project named **luamake** (actboy168/luamake, a
C+Lua build tool) already uses that name. This project does not rename it
unilaterally. Alternatives if a rename is wanted:

| Name | Note |
| --- | --- |
| `luamake` | current name; conflicts with the existing project |
| `lmake` | short, but also used by unrelated tools |
| `luabuild` | descriptive, low collision |
| `xluamake` | signals the xmake.lua compatibility |
| `luabake` | distinctive |
| `lpm` | too close to "Lua package manager" |

The decision belongs to the author; the code and docs use `luamake` today.
