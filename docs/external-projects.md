# External projects corpus (generation 5)

> **Relay 3 status:** the external corpus was not re-executed fully at the
> final G6 candidate. The last full differential run belongs to `bbe53df`
> (Xmake 14/14, luamake 13/14). At the final candidate the fast differential
> subset ran (`lua corpus/runner.lua --subset basic`): **41/41 compatible**,
> and `co` was re-run through the external runner:
> **equivalent-build** (both Xmake and luamake build it). Re-run the command
> below for a full comparison.

Fourteen authentic upstream repositories that use `xmake.lua` as their own
build system. They are cloned by hand (never vendored or modified) and
pinned by commit in `corpus/external_g5.lua`; `corpus/external_runner.lua`
builds a pristine copy of each (`git archive HEAD`) twice: once with real
Xmake 3.1.3 and once with luamake, then compares the outcomes.

## Acquisition

```sh
git clone <repo> build/corpus/external-g5/<name>
git -C build/corpus/external-g5/<name> checkout <commit>
```

The runner never touches the clone; each side gets its own copy under
`build/corpus/g5/<name>/{xmake,luamake}`.

## Reproduction

```sh
# optional environment for the luamake side: a package repository and a
# shared package cache; both are configuration, not project modifications
LUAMAKE_XMAKE_REPO=$PWD/build/xmake-home/.xmake/repositories/xmake-repo \
LUAMAKE_PACKAGE_CACHE=$PWD/build/corpus/g5-cache \
LUAMAKE_PREFER_SYSTEM=1 \
lua corpus/external_runner.lua
```

It writes `build/corpus/g5/results.lua` with the per-project outcome.

## Current results (generation 5, last full run)

Re-run in generation 7 (2026-12-14) at the G7 tree with the environment
above: **14/14 build with Xmake, 13/14 with luamake, 13 equivalent-build**.
The two projects that failed without the environment hooks (`c-tour`:
cunit, `pybind11_xmake`: pybind11) build again once `LUAMAKE_XMAKE_REPO` and
`LUAMAKE_PREFER_SYSTEM=1` are set; `xmake-template` remains the only
incompatibility. No project was dropped from the denominator.

| Project | Xmake | luamake | Class | Notes |
| --- | --- | --- | --- | --- |
| tbox | ok | ok | equivalent-build | real configure checks via its own `check_interfaces` module |
| sv | ok | ok | equivalent-build | |
| fileSys | ok | ok | equivalent-build | |
| co | ok | ok | equivalent-build | |
| hn-vm-c | ok | ok | equivalent-build | |
| hn-toolkits-c | ok | ok | equivalent-build | |
| apue-xmake | ok | ok | equivalent-build | `remove_files` scoping |
| ACM-Xmake-Template | ok | ok | equivalent-build | |
| template-xmake-cpp | ok | ok | equivalent-build | inline `package()` DSL (ms-proxy) |
| xmake-template | ok | fail | incompatible | needs C++ modules (scanner/header units) and a git-sourced package built by Xmake |
| TemplateCppProject | ok | ok | equivalent-build | |
| c-tour | ok | ok | equivalent-build | CUnit built from source through its CMake recipe |
| raylib-xmake-starter | ok | ok | equivalent-build | system raylib through pkg-config (prefer-system) |
| pybind11_xmake | ok | ok | equivalent-build | pybind11 header package + host Python includes |

## Denominators

These are never mixed with the self-authored differential corpus:

- projects attempted: **14**
- buildable with real Xmake 3.1.3 here: **14**
- built with luamake: **13**
- equivalent build (both succeed): **13**
- incompatible (Xmake succeeds, luamake fails): **1**
- both fail: 0
- blocked by the environment: 0
- missing clone: 0

External compatibility is therefore **13/14 (92.9 %)** of the projects that
Xmake itself can build here. This is a corpus-specific number, not general
Xmake compatibility. The remaining project needs the C++ modules subsystem;
it is documented instead of special-cased.

## What each side really did

- luamake's own engine parsed every `xmake.lua`, planned the graph and drove
  the compilers/archivers.
- Some packages were built by recipes that invoke an external build system
  (CUnit through CMake). That is interoperability with the package
  ecosystem, recorded in the package metadata, not luamake's native build
  engine.
- Some packages were provided by the host (raylib via pkg-config, Python
  headers for pybind11). They are labelled as system packages.
- `xmake-template` is not counted as built: its package is a git source that
  its own recipe builds with Xmake, and the target uses C++ modules.

## Generation 8 re-run (current tree)

The same 14 pinned projects, on the G8 tree (after the Clang modules backend),
with the corpus host environment made explicit (the local Xmake package
repository and system packages, so package resolution is not the variable):

```sh
LUAMAKE_XMAKE_REPO=$PWD/build/xmake-home/.xmake/repositories/xmake-repo \
LUAMAKE_PREFER_SYSTEM=1 LUAMAKE_PACKAGE_CACHE=$PWD/build/corpus/package-cache \
PATH=$PWD/build/xmake-bin:$PATH XMAKE_GLOBALDIR=$PWD/build/xmake-home/.xmake \
LD_LIBRARY_PATH=$PWD/build/deb-ncurses/data/usr/lib/x86_64-linux-gnu:$PWD/build/deb-tinfo/data/usr/lib/x86_64-linux-gnu \
lua corpus/external_runner.lua
```

Result: Xmake 14/14, luamake 13/14, equivalent 13, incompatible 1
(`xmake-template`), both-fail 0, divergent 0, missing 0.

Honest attribution:

- Without those environment hooks the same run is 11/14: `c-tour`
  (cunit), `pybind11_xmake` (pybind11) and `xmake-template` (lbyte.stx) fail
  on package resolution, which is an environment difference, not a luamake
  incompatibility.
- `xmake-template` now gets past C++ modules (the `lbyte.stx` package builds
  once `xmake` is on `PATH` for its recipe) and stops at
  `import('core.project.config')` from `xmake/modules/cfg/triple.lua`: the
  project imports Xmake's own internals. That is not a generic build
  capability; the exact incompatibility is documented instead of being
  special-cased by project name.
- The modules part of that project was the historical blocker and is now
  implemented for both GCC and Clang.

The expansion toward 30 projects uses `--entries corpus.external_extra`
(projects already cloned on this host, pinned at their present commit) and is
recorded separately when that probe finishes.

## Expansion probe (G8)

`corpus/external_extra.lua` pins the 28 further authentic projects already
cloned on this host (commit and origin recorded) and is run with
`lua corpus/external_runner.lua --entries corpus.external_extra` plus the
environment above. Every project is reported, none is dropped:

| Classification | Count |
| --- | ---: |
| probed | 28 |
| buildable with Xmake 3.1.3 here | 2 (`ctxco`, `ttp`) |
| built with luamake | 1 (`ctxco`) |
| equivalent build | 1 (`ctxco`) |
| incompatible | 1 (`ttp`) |
| both fail (Xmake itself fails) | 26 |

Most of the 28 predate Xmake 3.x (they call `add_headers`, `on_test`,
`is_host`, `on_package`, have no root `xmake.lua`, or no longer compile with
this toolchain), so they cannot enter the denominator: the definition is
"projects Xmake can build here". `ctxco` needed two generic fixes to build
with luamake: Xmake's scoped `target_end()` and ignoring language-standard
names that the reference Xmake does not forward (`gnu15`). `ttp` needed
`add_vectorexts` (now implemented: Xmake vector-extension names mapped to
compiler flags per architecture) and is now blocked by `tbox dev`, a
non-semver package version that the resolver does not offer; that limit is
documented instead of special-cased.

Combined corpus state: **16 Xmake-buildable projects** (14 original + 2
probed), **14 equivalent**, 2 incompatible, 26 both-fail, 0 missing. The
target of 30 Xmake-buildable projects is **not reached** in this session: it
needs new authentic clones, and the remaining local clones do not build with
Xmake 3.1.3 on this host.

### Probe 8 (2026-12-19, stopped early to keep the host free)

Nine new authentic projects cloned from GitHub code search (repos containing
`xmake.lua`) were built with the reference Xmake 3.1.3:

| Outcome | Count | Projects |
| --- | ---: | --- |
| builds with Xmake | 2 | `AmelieHeinrich/Termina`, `AmethystAPI/Better-Inventory` |
| Xmake build fails here | 7 | see `build/corpus/probe8/results.tsv` and each `xmake-build.log` |

The probe was stopped after nine projects because the development host must
stay free for lighter work; per-project logs are preserved. The luamake
differential for the two new buildable projects and further clones are the
next corpus step. Nothing from this probe is counted as equivalent yet.
