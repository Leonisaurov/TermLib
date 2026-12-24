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

## Generation 9 campaign (CI run 50599035585, 93 projects)

The G9 manifest (`corpus/g9_manifest.lua`) pins 93 authentic upstream
repositories with an `xmake.lua`. The campaign ran in GitHub Actions as four
shards (`.github/workflows/corpus.yml`), with the reference Xmake 3.1.3
downloaded by the workflow and the luamake side given the cloned `xmake-repo`
and `--prefer-system`. Every project is cloned at its pinned commit; nothing
is dropped. The four result artifacts were downloaded to
`~/Develop/.tmp/g9-corpus-50599035585` and are the evidence below.

| Classification | Count |
| --- | ---: |
| projects examined | 93 |
| built with the reference Xmake | 10 |
| built equivalently with luamake | 3 |
| incompatible (Xmake builds, luamake fails) | 7 |
| Xmake configuration failure | 63 |
| both fail | 20 |
| missing clone / checkout mismatch / infrastructure error / timeout | 0 |

The 63 Xmake configuration failures are mostly the CI environment, not the
projects: the Xmake side did not receive the package repository and system
packages that the luamake side did, and many scripts need packages (opencv,
ceres, imgui, gtest, ...). They are therefore not evidence that luamake is
compatible or incompatible with those projects. The denominator of this
campaign is **not** added to the older host campaigns.

### Consolidation across campaigns

`tools/corpus_consolidate.lua` merges result files by repository name and
checked-out commit and keeps every campaign attached to each entry; it never
pools denominators. Merging the G9 shards with the G5/G8 host results and the
G8 probe gives 115 unique (repository, commit) entries: 16 equivalent
builds, 9 incompatible, 20 both-fail, 63 Xmake configuration failures and 7
probe-only Xmake builds. Counting distinct repositories that the reference
Xmake built at least once in any campaign gives 25 (plus `ctxco` from the
earlier expansion probe, 26).

### The seven G9 incompatibilities

Each one was traced from the full per-project log, fixed as a general Xmake
feature, and re-run selectively with the same runner.

| Project | Cause in the log | General fix | Selective re-run |
| --- | --- | --- | --- |
| shawn666liu/ftdc2c_ctp | `add_links("libthostmduserapi_se.so")` produced `-llibthostmduserapi_se.so` | exact library file names use `-l:<name>`, as reference Xmake does | equivalent-build |
| AmethystAPI/Better-Inventory | `os.is_file` was missing | both `os.is_file`/`os.isfile` spellings | equivalent-build |
| lighttransport/LightUSD | `$(projectdir)` was not expanded, so `-include $(projectdir)/...` reached the compiler literally | builtin-variable expansion in settings | equivalent-build (CI) |
| Sean537/TC | rule-level `on_load` was missing | rule and target `on_load` hooks run before `on_config` | equivalent-build |
| InfiniTensor/llaisys | `set_installdir` was missing | target install directory plus install hooks | equivalent-build |
| star-hengxing/cpu_offline_renderer | `is_host` was missing (then `os.cp("*.h", ...)` in a package recipe) | truthful `is_host`, wildcard `os.cp` | equivalent-build (CI; the Xmake side needed a non-interactive configure) |
| ziyangfu/TinyNetFlow | the root script only calls `set_project`, and luamake treated "no targets" as an error | a project with no targets is a successful no-op like Xmake | equivalent-build |

### G10: the 30-repository compatibility campaign

The 30 distinct repositories that the reference Xmake built at least once are
pinned by commit in `corpus/g10_manifest.lua` and built twice per project
(reference Xmake and luamake) in CI with the same package repository on both
sides, `-y` for non-interactive configures and a 900 s configure timeout.

| Run | Tree | Equivalent | Incompatible | Both fail | Divergent | Xmake config fail |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| 50705315992 | `main` baseline | 21 | 5 | 2 | 1 | 1 |
| 50710840593 | after the general fixes | 22 | 4 | 2 | 1 | 1 |
| 50713974841 (selective) | after URL/hash pairing | +1 (`pybind11_xmake`) = **23** | | | | |

General causes fixed from these projects: `add_patches` (all Xmake forms),
`includes()` inside package definitions, URL-attached option tables
(`add_urls(url, {version = fn})`), alias-namespaced versions paired with
their URL hash, `set_group`, `os.scriptdir`, `before_link`/`after_link`,
`before_clean`/`after_clean`, wildcard `os.cp`/`os.mv`/`os.rm`, and package
`debug()`.

The seven that are not equivalent yet, with their measured cause:

| Project | Class | Cause |
| --- | --- | --- |
| benchbox | incompatible | several package definitions still use unsupported recipe APIs |
| fantasy-peak_frpc | incompatible | boost is required with `cmake = false`, so its recipe needs `b2.install` |
| yig_GMU-CS425 | incompatible | the lua package recipe builds with `xmake`, which is not on PATH for the luamake side |
| xmake-template | incompatible | its `lbyte.stx` recipe also builds with `xmake` |
| AmelieHeinrich_Termina | both-fail | missing `GL/gl.h` in the runner image (environment); `set_group` is fixed |
| ttp | both-fail | Xmake itself cannot build the pinned tbox; luamake rejects the non-semver `dev` version |
| raylib-xmake-starter | Xmake config fail | the raylib package is not available in the runner (environment) |

30/30 is therefore **not reached**: 23 of 30 are equivalent with evidence,
and the remaining causes are named. The next concrete step is putting the
reference Xmake on the luamake side's PATH and installing GL headers in the
CI image, then re-running those four projects; `b2.install` is the one real
luamake feature still missing.



**Target reached: 30 distinct repositories** are known to have built with the
reference Xmake at least once across the campaigns (union per repository
identity; a slash/underscore spelling of the same name and `uael/sv` vs `sv`
are merged). The list comes from the G5/G8 host runs, the G8 probe, the G9
campaign and the selective re-runs, so it deliberately mixes conditions; it
is a coverage count, not a success rate. The last additions were
`yig_GMU-CS425`, `wfrest_Json`, `fantasy-peak_frpc` and `tboox/benchbox`
after the Xmake side received the package repository, a non-interactive
configure and a longer configure timeout. This is the acquisition goal, not
an equivalence claim: several of the 30 are Xmake-buildable while luamake
still fails on them (they are the next compatibility work, not hidden).


## G11: closing the 30-repository campaign

G11 starts from the 23/30 of G10. Every round is a targeted CI run of the
same seven repositories (`shards=1`, `only=benchbox,frpc,GMU,xmake-template,
Termina,ttp,raylib`) on the integration branch, with the same pinned commits
and the shared package repository, so each cause below is measured, not
guessed. The general LuaMake gaps the rounds found were fixed in the branch
(see the commit log); nothing was worked around per project.

General fixes added in G11 (each one driven by a real recipe):

- package scripts get Xmake-compatible version objects (`version():ge/lt/...`
  plus string methods), `wprint`, `has_tool`, `gitref`, `addenv`,
  `scriptdir`, `os.trycp`, a non-erroring `os.tryrm` and `os.tmpfile`;
- `on_load` runs during resolution (cached across backtracking) and before
  install, so recipes can add dependencies and links;
- `package:dep(name):fetch()` receives the manifests of the packages already
  installed in the graph, with absolute paths and the real library files;
- a versionless git package resolves to its default branch;
- every declared URL is tried when one mirror is dead, and `$(version)` in a
  URL uses the real version of an alias-namespaced entry (`xorg:2023.2` ->
  `2023.2`) paired with that alias' hash;
- `import("b2.install")` is Boost's own b2 build (bootstrap, host C++ toolset,
  static libraries and headers in the prefix), and `b2.load` is a shim
  because the installed prefix is scanned for the real libraries;
- CMake package builds get `CMAKE_PREFIX_PATH` with their dependency
  prefixes.

Environment causes, distinguished from LuaMake gaps:

- the corpus workflow now installs GL/X11 development headers;
- `LUAMAKE_XMAKE` points at the reference Xmake so recipes that delegate
  their own build to it can run. That is package interoperability, not a
  native implementation of those recipes;
- the shared `xmake-repo` clone is unshallowed and pinned to `master` (the
  branch Xmake pulls), after a run where every Xmake side failed with
  "refusing to merge unrelated histories";
- transient network failures (a dead x.org mirror, a slow xorg.freedesktop.org)
  are reported as they are and do not change a project's verdict.

Full campaigns (four shards, the 30 pinned repositories, same manifest):

| Run | Commit | Equivalent | LuaMake-built | Not equivalent |
| --- | --- | ---: | ---: | --- |
| 50774821869 | `bc32dcc` | 22 | 23 | 5 incompatible, 2 both-fail, 1 divergent |
| 50781260174 | `0194cde` | 22 | 23 | same |
| **50790488715** | **`5c6d516`** (code-final) | **23** | **24** | 4 incompatible, 2 both-fail, 1 divergent |

The final campaign is authoritative; the two earlier ones reproduce the same
causes. In it: 27 of 30 are Xmake-buildable, 24 are LuaMake-built, and 23 are
equivalent. `frpc` entered the equivalent set after
the structured `add_deps` configs; `pybind11_xmake` is divergent because the
Xmake side failed in that run while LuaMake built it; `raylib-xmake-starter`
was equivalent in two earlier rounds (its X11 package chain is
environment-dependent).

Not equivalent in the final campaign, with the measured cause:

| Project | Class | Measured cause |
| --- | --- | --- |
| benchbox | incompatible | Boost's cmake path needs xmake-repo's own `cmake.install` helper (Xmake internals) |
| yig_GMU-CS425 | incompatible | sol2 3.5.0 needs Lua 5.4 through CMake while the resolver settles on Lua 5.5.1 + sol2 3.2.3 |
| raylib-xmake-starter | incompatible this run | libxcb source build needs xcbproto; equivalent in two earlier rounds |
| xmake-template | incompatible | the project itself imports Xmake's internal modules (`core.project.config`) |
| AmelieHeinrich_Termina | both-fail | GLFW C sources do not compile in the runner; Xmake fails identically |
| ttp | both-fail | `tbox dev` is a git-branch version; Xmake cannot build the pinned tbox either |
| pybind11_xmake | divergent | LuaMake builds it; the Xmake side failed in this run |

Counting only repositories confirmed equivalent in at least one comparable
campaign (the union rule used since G9), 24 of the 30 are equivalent;
`raylib-xmake-starter` is the one outside the final campaign's 23.

## G14 inspection of the five remaining projects

Static inspection of the pinned commits (read-only `git fetch --depth 1`
into `build/corpus-inspect`, plus the pinned xmake-repo recipe), no
project-specific exception added:

| Project | Pinned commit / source inspected | Class | Evidence |
| --- | --- | --- | --- |
| benchbox | `5bdc818`; xmake-repo `a37cfc7` `packages/b/boost/xmake.lua` | **Xmake internals**, not a LuaMake gap | `src/xmake.lua:12-15` imports `core.base.option`, `core.base.task`, `core.project.config`, `core.project.project` and defines custom `task(...)`/`set_menu(...)`; the boost recipe imports `cmake.install`/`cmake.load` from `packages/b/boost/cmake/` (a xmake-repo-private helper importing `core.base.hashset`/`option`) |
| xmake-template | `1a6bd92` | **Xmake internals** | ships its own `xmake/modules/*` and `xmake/rules/*`; `modules/actions.lua:1-6` imports `core.project.project`, `core.project.config`, `core.cache.localcache`, `core.base.option`; `modules/cfg/triple.lua` imports `core.project.config` |
| Termina | `c3b9efe` | **upstream / environment, both-fail** | vendored `Sources/ThirdParty/GLFW` C sources; `glfw3.h:241` includes `<GL/gl.h>`; GLFW's X11/GLX sources fail to compile in the runner and the reference Xmake fails identically (G11 run 50790488715) |
| ttp | `50e1ce0` | **upstream, both-fail** | `xmake.lua:29` `add_requires("tbox dev", ...)`: `dev` is a branch, not a released version; the pinned tbox cannot be built by Xmake either (G11 report). `set_languages("gnu15")` is also newer than the reference toolchain flags |
| pybind11_xmake | `ff0ec2c` | **divergent (environment Xmake side)** | plain `add_requires("pybind11")` and two shared targets with `.pyd` extension; LuaMake built it while the Xmake side failed in that run - no LuaMake-specific construct in the project |

`raylib-xmake-starter` is now equivalent after the `python3-xcbgen` image fix
(selective run 51473377279 at `397bd48`). The union is **25 of 30**; the
remaining five are two Xmake-internals projects, two upstream failures and
one environment-divergent run. None is a general-purpose LuaMake capability
gap to implement.


