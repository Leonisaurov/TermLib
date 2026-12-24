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

## Onboarding smoke test (mandatory integration CI)

`python3 tests/dist_product.py` (run by the `g10.yml` distribution job)
exercises the whole archive-to-application workflow in an isolated temporary
directory:

- packages both source candidates under caller umasks `0022` and `0002` and
  checks the archives and `SHA256SUMS` are byte-identical;
- validates sorted tar members, zero owner/mtime, umask-independent normalized
  modes, no absolute/`..` members, deterministic `SHA256SUMS`, manifest
  verification and archive size/member budgets;
- verifies both `MANIFEST.sha256` files and loads TermLib from the unpacked
  TermLib archive; `verify` rejects unsafe manifest paths;
- installs into a prefix whose path contains spaces, exercises `init`,
  `build`, `run`, `test`, `package`, relocation, `inspect --json`;
- upgrades to a v2 tree (changed/new/removed files), checks user files survive
  and orphaned files are removed, then reinstalls the original tree to repair
  the previous version;
- rejects a tampered install manifest before deleting or moving anything
  (outside files and installed files stay untouched), runs concurrent
  packaging and concurrent installs (one coherent version, no transaction or
  lock directories), checks the `recover` CLI on a clean prefix, uninstalls to
  only user files, then to an empty prefix, and reinstalls.

Archives exclude **nested** `build/`, `.luamake/`, `.xmake/`, `__pycache__`
and `*.pyc`/`*.pyo` path components (including `apps/*/build`), so packaging
after a local build does not ship generated artifacts. `tools/dist.lua
install` and `uninstall` validate manifest paths and install/upgrade only
touch files within the prefix; see [SECURITY_BOUNDARIES.md](SECURITY_BOUNDARIES.md).
Both Lua source and native C installers are transactional with crash recovery;
see the section above and [SECURITY_BOUNDARIES.md](SECURITY_BOUNDARIES.md).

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
lua tools/dist.lua recover PREFIX      # recover an interrupted install/uninstall transaction
```

### Transactional/recoverable Lua installer

`tools/dist.lua install/uninstall` (backed by `tools/dist_install.lua`) is
transactional on POSIX:

- new files are copied into `PREFIX/.luamake-install.stage` while the old
  installation remains live;
- the old manifest and files are moved into
  `PREFIX/.luamake-install.rollback` (atomic renames on the same filesystem)
  with a journal (`old.manifest`, `new.manifest`, `phase`);
- staged files are moved into place and the new manifest is written
  atomically; the rollback tree is then deleted and empty directories pruned;
- uninstall uses the same journal: files are moved into rollback, the commit
  phase is recorded, then the rollback tree is deleted. A crash during
  `uninstall_committed` is finished by the next operation;
- the next `install`, `uninstall` or `recover` rolls back an interrupted
  `moving_old`/`placing_new`/`uninstall_moving` transaction, or finishes a
  committed one. Unmanaged user files are preserved and restored on rollback;
- `.luamake-install.lock` serializes concurrent operations on one prefix;
  `package` serializes concurrent packaging runs on `build/dist/.package-lock`
  so stage/archive bytes never race.

The C native installer (`tools/native_install.c`) has the equivalent
journaled recovery, transactional uninstall, stale-owner lock handling and
`recover PREFIX` command. It is covered by `tests/native_install_check.py`
(journal states, failed-upgrade rollback, unsafe manifest, concurrent
installs, normal uninstall) and the existing native distribution check.

The luamake distribution is portable: the launcher resolves its root as
`bin/..`, so the installed tree runs from any directory without the
development checkout. The TermLib distribution contains the framework,
luamake, Studio, apps, examples, tests, tools and docs; `lua tests/run.lua`
passes inside it.

## Candidate verification (G14 final / eb797c0: 0.5.0-dev)

At the integrated DYNABI 6 + Interop code candidate `eb797c0` (clean
`git archive` extraction, `lua tools/dist.lua package` run twice
byte-identically):

| Archive | Files | SHA-256 |
| --- | ---: | --- |
| `termlib-0.5.0-dev.tar.gz` | 395 | `41fa311874de7aa11d9741b58bcab936caa74c1aa07396f6cde0701d6645f5eb` |
| `luamake-0.5.0-dev.tar.gz` | 76 | `9c573300ec3bbed826b69cda0be0a76efda3f93101cb078606ba8de49cff811b` |

`tools/dist.lua install` into a clean prefix and `bin/luamake --version`
(`luamake 0.5.0-dev`) succeeded; `uninstall` left the prefix empty (0
entries). The independent Q11 run `51597901696` reproduced both hashes and
passed the native distribution check at the same `eb797c0` pin. The archive
includes `docs/`, so
later documentation commits change these bytes: the hashes belong to the
`eb797c0` extraction, never a later tree. Earlier at `88741fa` the same check produced 393 files `a7d566de...` and 76
files `a19bf48a...`, intermediate `6aac559` produced 395 files `df844f26...`
/ 76 files `dc95692e...`, `8cf8ae4` produced `93ab08af...` /
`163d2e51...`, `ba21510` produced `9f8b04fe...` / `cf1903ba...`, `fcd15c3` produced
`5bdfad94...` / `6486bcc7...`, and `a55476f` produced `d788ea0b...` /
`8b66e186...`; those
bytes also belong only to those historical extractions. Since `db1cecd` the
tarballs normalize member modes (`--mode=u=rwX,go=rX`) so the bytes do not
depend on the caller umask, and test caches are excluded. LÖVE Native packages carry their
own `love-native.json` dependency manifest with per-file SHA-256 hashes (see
`love-native.md`).

## Candidate verification (generation 9: 0.5.0-dev, historical)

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

## Component status and guarantees (G14.5; Q9 reconciled)

One verdict never covers the whole ecosystem: each track has its own scope and
its own acceptance. The independent Quality Lab decides per component. The
latest consolidated round is Q9 (`feat/quality-lab` `2b18ee9`), which tested
product `2c4f2f8` with integrated compiler subtree `d560842` based on LuaNC
`ab920b2` (**DYNABI 4**); independent LuaNC `b29a86f`/`8c9ed1e` was DYNABI 5.
Q9 is closed and there is no active Q10 campaign. The later checkpoints
`978df44` (DYNABI 5, merged `4805c45`) and `9ba5959` (DYNABI 6, merged
`21b013f`; integration product `5dfe2e7`) are distinct and not covered by Q9;
the DYNABI 6 product has independent verdict pending/unavailable, except
the focused Q11 validation at `eb797c0` (lab `36bd7b5`; runs 51597901696 and
51597911609) which passed its scripted gates and independent LÖVE
Linux x86-64 job; Q9 is unchanged and Q11 is not a full ecosystem
acceptance.

| Track | What ships / how it runs | Status |
| --- | --- | --- |
| **TermLib conventional** | `src/` + the six applications on a Lua interpreter | accepted (Q5 `53d9671` APROBAR, Q7 `dede078` APROBAR, Q9 `2c4f2f8` APROBAR) |
| **LuaMake conventional** | `bin/luamake` + `luamake/` on a Lua interpreter | accepted (Q5 `53d9671`, Q7 `dede078`, Q9 `2c4f2f8` APROBAR) |
| **Studio** | the IDE on TermLib + LuaMake | accepted with the documented QA-021 limitation (Q5/Q7 APROBAR CON CONDICIONES; Q9 `2c4f2f8` APROBAR CON CONDICIONES). Q11 at `eb797c0` re-executed QA-021 as PASS 3/3, 19 checks each with `lua-language-server 3.19.4` on PATH; Q9 remains historical |
| **TermLib Native** | the native distribution above (LuaNC-compiled LuaMake and apps) | distribution accepted (Q4/Q7 and Q9 `2c4f2f8` APROBAR); the launcher is RECHAZAR at Q9 (`2c4f2f8`) with QA-020 open and outside the alpha claim. Q11 at `eb797c0` re-executed QA-020 as PASS (independent launcher probe with `LUA` unset/masked interpreters plus explicit override); Q9 remains historical |
| **LuaNC** | the compiler/runtime in `compiler/` | experimental, not accepted: Q9 at `2c4f2f8`/`ab920b2` (DYNABI 4) AOT strict RECHAZAR (9/32) and Native Dynamic RECHAZAR (15/32), QA-003/023/025/026/031/032/033/035/036; independent branch `b29a86f`/`8c9ed1e` DYNABI 5; later DYNABI 5/DYNABI 6 products not independently accepted (DYNABI 6 `5dfe2e7` verdict pending/unavailable). Q11 at `eb797c0` (DYNABI 6) passed focused ABI/compiler/corpus/Interop/sanitizer gates, but focused official has known `errors:46`/`gc:122` failures and 0 NEW, so strict AOT and Native Dynamic remain RECHAZAR; QA-003/035/036 open |
| **Interop SDK** | `compiler/interop/` integrated on DYNABI 6 (`eb797c0`) | accepted only in its own scope (Q4/Q6 APROBAR at `9e300d8`); Q9 at `2c4f2f8` **NO VERIFICADO**; I5 `9c682b9`/`aa0bc24` integrated into `eb797c0` on DYNABI 6; Q11 focused independent validation at `eb797c0` passed gcc/clang 25/25, ASan/UBSan 25/25 (also with GC stress 50), install 8/8 and audit on Linux x86-64; QA-033 corrected with executed evidence; Q9 historical verdict unchanged |
| **LOVE Native** | opt-in LÖVE engine + AOT registry, LuaMake lifecycle, platform packages | experimental, Q9 **RECHAZAR como experimental** (Q9 historical at `2c4f2f8`); Q11 at `eb797c0` independently executed Linux x86-64 L1/L2/L3/video/joystick/portable-package and passed (QA-034 corrected); LÖVE Native remains experimental/opt-in, cross-platform CI is owner evidence not independent acceptance |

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
