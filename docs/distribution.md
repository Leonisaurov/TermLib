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
lua tools/gen_rockspec.lua 0.5.0     # writes termlib-0.5.0-1.rockspec
```

Verified at the G8 candidate (isolated tree under `build/dist`):

```sh
luarocks --tree $PWD/rocks --lua-version 5.4 make termlib-0.4.0-1.rockspec
LUA_PATH="$PWD/rocks/share/lua/5.4/?.lua;$PWD/rocks/share/lua/5.4/?/init.lua;;" \
  lua5.4 -e 'local tui = require("termlib"); print(tui.version, type(tui.commands), type(tui.inspect), type(tui.plugin), type(tui.document.indexed))'
luarocks --tree $PWD/rocks --lua-version 5.4 remove termlib
```

The rock loads (including `document.indexed`, `commands`, `inspect`,
`plugin`, `async`, the G8 widgets and `unicode.sanitize`) and uninstalls
cleanly (only LuaRocks' own manifest remains). The rockspec lists 61 modules;
`tools/gen_rockspec.lua` regenerates it from the source tree. No repository is
modified or published. LuaRocks covers TermLib only; luamake is distributed
through `install`/the archive instead.

## Distribution candidates (`tools/dist.lua`)

The source candidates are built reproducibly (sorted members, zero
mtime/owner) with per-file SHA-256 manifests:

```sh
lua tools/dist.lua package            # build/dist/termlib-0.5.0-dev.tar.gz
                                      # build/dist/luamake-0.5.0-dev.tar.gz
                                      # build/dist/SHA256SUMS
lua tools/dist.lua verify DIR         # check an unpacked tree against MANIFEST.sha256
lua tools/dist.lua install PREFIX      # luamake: PREFIX/bin/luamake + PREFIX/luamake + PREFIX/shared
lua tools/dist.lua uninstall PREFIX    # removes exactly the installed files and empty dirs
```

The luamake distribution is portable: the launcher resolves its root as
`bin/..`, so the installed tree runs from any directory without the
development checkout. The TermLib distribution contains the framework,
luamake, Studio, apps, examples, tests, tools and docs; `lua tests/run.lua`
passes inside it.

## Candidate verification (generation 9: 0.5.0-dev)

From the archives in `build/dist`, unpacked under an isolated directory
(`~/Develop/.tmp/dist-g9`, outside the repository):

- TermLib archive (`termlib-0.5.0-dev.tar.gz`): `MANIFEST.sha256` verified
  (377 files); `lua tests/run.lua` inside the unpacked archive passed (687 at
  this snapshot; the archive now ships `corpus/` because the suite includes
  `test_corpus`). The `termlib-0.5.0-1.rockspec` installed into an isolated
  LuaRocks tree (`--lua-version 5.4`), loaded from an unrelated directory
  (`termlib` version `0.5.0-dev`, `commands`, `inspect`, `plugin`,
  `document.indexed` and `unicode.sanitize` all present) and was removed
  cleanly.
- luamake archive (`luamake-0.5.0-dev.tar.gz`): `MANIFEST.sha256` verified
  (73 files); `tools/dist.lua install` put 30 files under an isolated prefix;
  the installed launcher built and ran a C project in an unrelated directory;
  `tools/dist.lua uninstall` removed the 30 files and left the prefix empty
  (0 entries).
- The TermLib archive contains the framework, luamake, Studio, the
  independent applications, the package repository/SDK, examples, tests,
  corpus tooling and docs; the luamake archive contains luamake, the
  extension/repository examples and the compatibility docs.

## TermLib Native distribution (`tools/dist.lua native`)

A second, separate candidate for the native stack (LuaNC + natively compiled
LuaMake):

```sh
lua tools/dist.lua native                       # build/dist/termlib-native-0.5.0-dev.tar.gz
lua tools/dist.lua native-install PREFIX TREE    # TREE = unpacked archive
lua tools/dist.lua native-uninstall PREFIX
lua tools/dist.lua verify TREE
```

It ships `bin/luamake` and `bin/luanc` (both native), `bin/luanc-run` (the
single-executable form of `luanc run`, usable as `LUA`), the six TermLib
applications compiled natively under `apps/`, the LuaMake sources the runtime
needs (the package install driver and module lookup), its own copy of the
installer/uninstaller (`share/luamake-native/dist.lua`), the LuaNC C runtime
under `share/luanc/runtime`, and the LuaNC/installation docs. The native
LuaMake finds its sibling `luanc` and its sources relative to its own
executable, so the prefix is relocatable.

Install and uninstall use only the artifact: `bin/luamake-native-install`
(a small POSIX C program built with the distribution) installs an unpacked
tree into a prefix and removes it again, so neither operation needs a host
Lua interpreter. Installing over an existing prefix is an upgrade: it is
transactional (the new tree is staged inside the prefix, the old files are
moved aside, the manifest is replaced atomically) and any failure restores
the previous installation exactly. Files the old installation shipped and
the new one does not are removed; files the user created in the prefix are
never in the manifest and are never touched. `share/luamake-native/dist.lua`
keeps the equivalent Lua commands (`native-install`/`native-uninstall`) for a
host that prefers them.
The installed stack (LuaMake, LuaNC, the applications) never invokes an
interpreter; the only external requirement to *build new programs* is a C
compiler and the target's C headers, because both static and dynamic
compilation emit C.

`tools/dist_native_check.sh` (run by the `g10.yml` native-distribution job)
is the acceptance check: build, `MANIFEST.sha256` verification, install from
the artifact, deletion of the unpacked tree, relocation of the prefix, then -
with every Lua interpreter masked - a C project and a Lua project through
`bin/luamake`, a package installed from a local repository, `bin/luanc-run`,
an explicit AOT compile (`--aot=strict --emit=exe`), all six applications on
a PTY (expected marker, reaction to a key or resize, exit code 0, termios
restored, low idle CPU), and a complete uninstall. It also verifies that an
upgrade and a rollback leave the C runtime file set untouched (no live
runtime file is ever an orphan), that a launcher generated by the native
LuaMake runs with no interpreter when `LUA` is unset, and that an explicit
`LUA` override still invokes the chosen interpreter. Requirements
(documented, not bundled): a C compiler (`cc`) and the C development headers
for the target, because dynamic chunks are compiled at run time - that is the
same `cc` the LuaMake build itself uses.

Archives are reproducible: two `lua tools/dist.lua package` runs at the same
commit produce byte-identical `.tar.gz` files (sorted members, zero mtime,
owner and group, numeric owner; checked twice consecutively at one commit).
The hashes recorded in `G14_STATE.md` belong to the commit named there; the
archive includes `docs/`, so a later documentation commit changes them.

Both distributions are **internal candidates**: nothing is published.

## Component status and guarantees (G14.5)

One verdict never covers the whole ecosystem: each track has its own scope and
its own acceptance. The independent Quality Lab decides per component (its
latest consolidated verdicts at the G14 reconciliation: Q9, `2b18ee9`).

| Track | What ships / how it runs | Status |
| --- | --- | --- |
| **TermLib conventional** | `src/` + the six applications on a Lua interpreter | accepted (Q5 APROBAR, Q7 APROBAR) |
| **LuaMake conventional** | `bin/luamake` + `luamake/` on a Lua interpreter | accepted (Q5/Q7 APROBAR) |
| **Studio** | the IDE on TermLib + LuaMake | accepted with the documented QA-021 limitation |
| **TermLib Native** | the native distribution above (LuaNC-compiled LuaMake and apps) | distribution accepted (Q4/Q7 APROBAR); the launcher keeps QA-020 open and is outside the alpha claim |
| **LuaNC** | the compiler/runtime in `compiler/` | experimental, not accepted (QA-029, QA-031, QA-032, QA-033, QA-003, QA-023, QA-025, QA-026 per Q5/Q7) |
| **Interop SDK** | `compiler/interop/` on its own front | accepted only in its own scope |
| **LOVE Native** | opt-in LÖVE engine + AOT registry from the Interop front | experimental, not accepted (not executable in the lab yet) |

The conventional alpha claim is TermLib + LuaMake + Studio. A native or
experimental component is never presented as part of it, even when its own
pipeline is green: a green CI is a candidate signal, not an acceptance.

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
