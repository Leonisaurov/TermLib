# Xmake reference and differential corpus

Real Xmake is used only as a compatibility reference and audit tool. It is
never part of the build engine.

## Acquisition (recorded, reproducible)

| Item | Value |
| --- | --- |
| Version | `xmake v3.1.3+HEAD.e844abc` |
| Source | https://github.com/xmake-io/xmake/releases/download/v3.1.3/xmake-bundle-v3.1.3.linux.x86_64 |
| Kind | official standalone Linux x86_64 bundle |
| SHA-256 | `7bafe5bfde5cd57bc961c4fd6fe1b8bc20b349ee02cdbc9b45d63f44daa621af` |
| Location | `build/xmake-ref/` (build directory, never installed system-wide) |

The bundle needs `libncurses.so.6`. The host only provides `libncursesw.so.6`
with `NCURSESW6_*` symbol versions, which the bundle cannot use. Isolated
compatibility libraries were extracted into `build/` from Debian packages
(nothing was installed on the system):

| Package | SHA-256 | Extracted to |
| --- | --- | --- |
| `libncurses6_6.6+20260608-2_amd64.deb` | `3ee979715749050d4b1fe3bd2bb54a0587d898ee6af54e23af4efb1c3b79de5d` | `build/deb-ncurses/` |
| `libtinfo6_6.6+20260608-2_amd64.deb` | `14682d1f6e35df22df0fe1eb2c09418aff0e29e2ea5a7bc0aa1bcd37192ba5a7` | `build/deb-tinfo/` |

Xmake runs with an isolated home (`build/xmake-home`), so no user files are
touched:

```sh
HOME=$PWD/build/xmake-home \
LD_LIBRARY_PATH=$PWD/build/deb-ncurses/data/usr/lib/x86_64-linux-gnu:$PWD/build/deb-tinfo/data/usr/lib/x86_64-linux-gnu \
./build/xmake-ref/xmake-bundle-v3.1.3.linux.x86_64 --version
```

Execution is what matters: the bundle was run for every corpus scenario, not
merely downloaded.

## Differential corpus

`corpus/runner.lua` is the corpus runner (pure Lua):

```sh
lua corpus/runner.lua                      # all subsets
lua corpus/runner.lua --subset basic       # basic C/C++ subset
lua corpus/runner.lua --only cpp-binary --verbose
```

Every scenario in `corpus/scenarios.lua` is a small project with one
`xmake.lua` and its sources. The runner copies it twice, builds it with real
Xmake and with luamake, and compares:

1. build success,
2. produced artifacts (binary / `lib*.a` / `lib*.so` found by target name),
3. program output for scenarios that run something.

Xmake runs as `cd <dir> && xmake -P . ...` because Xmake 3 ascends to an
enclosing project otherwise; luamake runs with `-P <dir>`.

Classifications (all scenarios stay in the denominator):

- `compatible`: both build and behave equivalently.
- `partial`: both build, artifacts/output differ.
- `incompatible`: Xmake builds, luamake does not.
- `divergent`: luamake builds, Xmake does not (never counted as success).
- `invalid`: both fail, for scenarios that are supposed to fail.
- `mismatch`: Xmake failed on a scenario expected to succeed (usually a
  scenario authoring problem, recorded as such).

## Results (Xmake 3.1.3, luamake 0.3.0, Linux x86_64)

| Subset | Total | Compatible | Partial | Incompatible | Divergent | Mismatch |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| basic (target: >= 90%) | 41 | **41 (100%)** | 0 | 0 | 0 | 0 |
| advanced | 6 | 5 (83.3%) | 0 | 0 | 1 | 0 |
| legacy external set (G4) | 5 | 0 | 0 | 0 | 0 | 5 |

Generation 5 replaced the legacy external set with 14 authentic pinned
projects: 13/14 build with luamake (all 14 build with Xmake 3.1.3 here). See
[external-projects.md](external-projects.md); the old set is kept above as
history.

The basic subset covers: C/C++/mixed binaries, static and shared libraries,
executables linking dependencies, include/define propagation, `cflags`/
`cxxflags`, globs and exclusions, multiple targets, transitive deps, `-lm` and
pthread, debug/release modes, options, subprojects via `includes`, static-only
and shared-only artifacts, header-only targets, C99/C11/C++17, paths with
spaces and Unicode, dashed target names, nested dirs, quoted defines, a Clang
toolchain, and error scenarios (invalid C, missing source).

Advanced: custom rule (divergent - luamake builds it, Xmake needs the object to
be registered a second time, see below), `before_build` hook, quoted and
metacharacter paths, C++17 and C11 features.

## Semantic differences found by the corpus (and what was done)

Fixed in luamake:

- C++ targets were linked with the C driver: now the linker is `g++`/`clang++`
  when any C++ object is present.
- Static library order for transitive deps was wrong (undefined references):
  libraries are now emitted dependents-first.
- Generated flags (`-D`, `-I`, `-L`, `-l`) were passed unquoted: a define
  like `GREETING="hi"` broke. They are shell-quoted now.
- Paths in an included subproject resolved against the project root instead
  of the including script's directory.
- Project-scope `add_rules(...)` was rejected (Xmake accepts it).
- `headeronly` targets, `add_headerfiles`, and `target:add("objectfiles")`
  were unsupported.
- A rule's `on_build_file` ran *before* the default compile; Xmake lets it
  replace the compile. luamake now skips the default compile for matching
  files.
- `path.*` and `os.mkdir` helpers were missing from the script environment.

Remaining documented differences:

- `custom-rule` is divergent: with Xmake, a rule that compiles the object must
  also register it (`target:add("objectfiles", ...)`) *and* Xmake's linker
  still did not pick it up in this version; luamake links it. This is recorded
  as a divergence, not a success.
- Xmake's `add_includedirs(..., {public = true})` propagation is implemented:
  only flags marked public are exported to dependent targets.
- Xmake default warning flags/std versions differ from luamake's minimal flag
  set; equivalence here is functional (same program output), not binary.

## External projects (pinned, local builds only)

Cloned into `build/corpus/external/`; see `corpus/external.lua`.

| Project | Commit | License | Xmake | luamake |
| --- | --- | --- | --- | --- |
| tboox/ltui | 6933a4363b77 | Apache-2.0 | fails: `luaL_checkint` removed in Lua 5.5 used by the C module | fails: `set_xmakever` unsupported |
| hack0z/luject | 8e136f3f8538 | Apache-2.0 | fails: package `lief` install failed | fails: `set_xmakever` unsupported |
| longbai/xmake-cpputest | c32f9d00c258 | not specified | fails: legacy `set_enable()` no longer exists | fails: `set_warnings` unsupported |
| moheng233/quickjs-xmake | ba12ef248f86 | not specified | fails: missing quickjs submodule source (`cutils.c`) | fails: `set_showmenu` unsupported |
| MaxwellGengYF/lua-runtime | 62372dfacb8d | MIT | fails: dependency `mimalloc` target not found | fails: `set_xmakever` unsupported |

None of the five external projects builds in this environment, so none is
counted as a success. The table records the real failure causes on both sides
instead of dropping them.

## Honest limitations

- One Xmake version (3.1.3) on one machine; older projects target older Xmake
  APIs.
- Corpus outcomes are functional equivalence, not binary identity.
- The legacy external set needed older toolchains/submodules/packages; the
  generation-5 corpus replaced it.
- Xmake's own package repository is now consumed by luamake as a package
  repository (Xmake-style definitions), with C++ modules still unsupported.
