# Xmake compatibility matrix

luamake executes `xmake.lua`-style scripts, but it is its own build tool: it
does not embed xmake and does not implement every xmake feature.

**Important:** Xmake 3.1.3 was obtained and executed in generation 4 and a
differential corpus was run (see [xmake-reference.md](xmake-reference.md)):
the basic C/C++ subset reached 41/41 functional equivalence. In generation 5,
14 authentic external projects were pinned. Generation 9 ran 93 pinned
projects in CI: 10 built with the reference Xmake, 3 equivalently with
luamake and 7 were incompatible (all 7 were then fixed as general features
and re-run selectively); see [external-projects.md](external-projects.md).
This matrix is still derived from Xmake's documented semantics plus
luamake's own tests, because the corpus covers a subset, not every API.
Statuses marked as verified refer to luamake's tests or the corpus, not to a
full Xmake replication.

Legend: ✅ compatible · 🟡 partial / different semantics · ❌ incompatible ·
⬜ not implemented.

## Project and configuration

| Feature | Status | Notes |
| --- | --- | --- |
| `set_project`, `set_version` | ✅ | used by `package` |
| `set_languages` | 🟡 | only used as `-std=` for native compiles; Lua target languages are irrelevant |
| `add_includedirs` (project scope) | 🟡 | luamake extension: xmake only has target scope; here it also sets project-wide `-I`/`package.path` |
| `includes` | ✅ | relative to the including file |
| `option` / `set_default` / `set_values` / `set_description` / `option_end` | ✅ | values come from `--key=value` |
| `--mode=debug/release` | ✅ | debug `-g -O0`, release `-O2 -DNDEBUG` for native |
| Other modes | 🟡 | accepted as an option value, no extra flags |
| `is_os`/`is_plat`, `is_arch`, `is_mode`, `get_config` | ✅ | host detection via `uname` |
| `is_host`, `is_cross` | ✅ | the host is the target (no cross targets in luamake); `is_host()` with no argument is true |
| Per-OS/arch configuration | ✅ | plain Lua `if` in `xmake.lua` |
| `set_configvar`, `add_configfiles` | ✅ | template substitution (`${NAME}`, `${define NAME}`, `${undefine NAME}`), `onlycopy`; options' configvars apply only when the option is enabled |
| `set_policy` | 🟡 | recorded in the project; policies that would change luamake behaviour are not silently faked |
| `set_xmakever` | ✅ | recorded (luamake is not Xmake; a project needing a missing API still fails on that API) |
| `set_config` / `has_config` / `get_config` | ✅ | option values from `--key=value` |
| `$(projectdir)`, `$(builddir)`, `$(scriptdir)`, `$(mode)`, ... in settings | ✅ | builtin variables are expanded in flags, defines, link settings and target settings |
| A project with no targets | ✅ | successful no-op, as the reference Xmake |
| Xmake helper modules (`os.*`, `io.*`, `path.*`, `table.join`, `cprint`) | 🟡 | the subset real projects use: file/dir tests, wildcard `os.files`/`os.cp`/`os.mv`/`os.rm`, `os.exec*`, `os.iorun*`, `os.mkdir`, `os.host`/`os.arch`, `io.readfile`/`io.writefile`, path helpers; not every Xmake helper |

## Targets

| Feature | Status | Notes |
| --- | --- | --- |
| `target` | ✅ | duplicate names rejected |
| `set_kind("binary"/"static"/"shared"/"phony")` | ✅ | native or Lua depending on source extensions |
| `set_kind("bundle")`, `set_kind("test")` | ✅ | luamake Lua-specific extensions |
| `set_kind("headeronly")` | ✅ | no artifact; exported include dirs/defines reach dependents |
| `set_kind("object"/... )` | ❌ | rejected with the list of supported kinds |
| `add_files`, `remove_files` | ✅ | globs; both resolved relative to the including script |
| `add_deps` | ✅ | build order, cycle detection, native library linkage |
| Target object methods (`target:add/get/set`, `is_plat`, `has_tool`, `targetfile`, `scriptdir`) | 🟡 | supported; `target:name()` is shadowed by the `name` data field (read `target.name` instead) |
| `add_rules` | 🟡 | simplified rule model (`on_build_file`, `on_link`, `set_extensions`); `mode.*` and `plugin.*` rules are recognized as no-ops |
| `set_basedir`, `set_outputdir`, `set_entryfile`, `set_entrymodule`, `set_default` | ✅ | |
| `set_targetdir`, `set_objectdir`, `set_dependir` | 🟡 | `set_targetdir` supported; the others give a clear diagnostic |
| `set_installdir` | ✅ | install/uninstall place the artifact under `PREFIX/<installdir>/<file>`; `.` means the prefix root |
| `add_includedirs`, `add_defines`, `add_cflags`, `add_cxxflags`, `add_ldflags`, `add_links`, `add_linkdirs` | ✅ | a link that already names a library file (`libfoo.so`, `bar.a`) becomes `-l:<name>`, exactly like Xmake |
| `add_syslinks` | 🟡 | mapped to `-l` (same on glibc) |
| `add_frameworks` | ⬜ | macOS-only in xmake; clear diagnostic |
| `add_vectorexts` | ⬜ | clear diagnostic |
| `set_toolchains("gcc"/"clang")` | ✅ | also `set_toolchain` |
| `set_toolchains` (cross triple or `{cc,cxx,ar}` table) | ✅ | e.g. `aarch64-linux-gnu` resolved on PATH |
| `set_toolchains` (MSVC/others) | ❌ | only POSIX compilers; other names rejected |
| `set_toolset` | ⬜ | clear diagnostic |
| `set_languages` (target) | 🟡 | C/C++ standard only |
| `set_warnings`, `set_optimize`, `set_symbols`, `set_strip`, `set_fpmodels`, `set_encodings`, `set_exceptions`, `set_basename`, `add_rpathdirs`, `add_options` | ✅ | mapped to gcc/clang flags where meaningful |
| `set_extension`, `set_runargs`, `add_tests` | ✅ | output suffix, run arguments and registered test commands |
| Flags marked `{public = true}` | ✅ | exported to dependent targets; private flags stay private (Xmake semantics) |
| `.S` assembly sources | ✅ | compiled through the C compiler driver |

## Hooks

| Hook | Status |
| --- | --- |
| `on_run`, `on_build`, `before_build`, `after_build`, `before_run`, `after_run` | ✅ |
| `on_config`, `on_load`, `on_link`, `on_install`, `on_clean` | ✅ (target and rule level where Xmake allows both) |
| `before_install`, `after_install` | ✅ (run by the install task) |
| `on_prepare`, `on_uninstall`, `before_link`, `after_link`, `before_clean`, `after_clean` | ⬜ (clear diagnostic) |

## Rules

| Feature | Status | Notes |
| --- | --- | --- |
| `rule(name)` + `set_extensions` + `on_build_file` + `on_link` | 🟡 | hooks run before the default file build; `on_build_file` cannot replace the compilation step |
| Built-in xmake rules | ⬜ | none are provided |

## Packages

| Feature | Status | Notes |
| --- | --- | --- |
| `add_requires("name constraint")` | ✅ | own manifest format or Xmake-style package definitions |
| `add_requires` with `configs` / `optional` / `system` | ✅ | configs are recorded and key the install directory; optional unresolvable packages are dropped; `system` forces system detection |
| `add_repositories` | ✅ | local dir, `file://`, `http(s)://` with `index.lua`, and xmake-repo layout (`packages/<letter>/<name>/xmake.lua`) |
| `add_packages` | ✅ | target and project scope, applied after resolution (with package dependency closure) |
| `add_find_package` | ⬜ | clear diagnostic; system packages are detected through pkg-config and the host Python runtime |
| xmake-repo package format | 🟡 | subset in `luamake/pkgdef.lua`: urls/versions/sha256, deps, configs, on_install/on_test, exported flags. `on_install` may invoke cmake/make/autoconf/meson through provided helpers, recorded as interoperability |
| Package source builds | 🟡 | native luamake does fetch/verify/extract/resolve/install; the recipe's external build system is not luamake's engine |
| LuaRocks rockspecs | ❌ | incompatible format (evaluated, not adopted) |

## Engine

| Feature | Status | Notes |
| --- | --- | --- |
| Per-file incremental compilation | ✅ | via content hashes |
| Header dependency tracking (depfiles) | ✅ | `-MMD -MF` |
| Invalidation on flag/toolchain/mode change | ✅ | part of the file signature |
| Dependency cycles | ✅ | detected with the full cycle path |
| Parallel builds (`-j`) | ✅ | dynamic ready queue over real OS processes (shared process engine) |
| Work-stealing / fully dynamic scheduling | 🟡 | dynamic queue with critical-path priority; work-stealing deliberately not implemented |
| Process timeouts / cancellation | 🟡 | timeouts by poll count; cancellation signals the whole process group (setsid + /proc identity, TERM then KILL); SIGINT cannot be trapped in pure Lua |
| Descendant supervision | 🟡 | process-group kill; descendants that leave the group are outside the guarantee |
| Artifact cache | ✅ | `.luamake/cache.lua`, atomic writes |
| Concurrent build protection | ✅ | advisory lock file |
| Interrupt handling | 🟡 | terminal state restored on Lua errors via `pcall`; SIGINT cannot be trapped in pure Lua |
| Reproducible output | 🟡 | stable ordering, but object files embed the working directory in debug info |
| C (gcc/clang) | ✅ | tested with real compiles |
| C++ (g++/clang++) | ✅ | same pipeline (`.cc/.cpp/.cxx`) |
| Static library | ✅ | real `ar` archive, verified with `file` |
| Shared library | ✅ | real `.so`, verified by linking and running a host program |
| MSVC / Windows toolchain | ❌ | POSIX shell assumed |
| Rust / Go / other languages | ⬜ | extension point: source-language dispatch in `build.lua` |

## Public compatibility vs Xmake internals

LuaMake implements the public Xmake interface: `xmake.lua` project files,
the documented package DSL and the `package.tools.*` helpers. Some recipes
depend on Xmake's own implementation modules instead; that is a different
category, not a compatibility bug.

| Observable | Depends on | Category |
| --- | --- | --- |
| benchbox: Boost built with CMake | xmake-repo's private `cmake/install.lua` helper | Xmake-repo internals |
| xmake-template | its project imports `core.project.config` | Xmake core internals |
| recipes that shell out to `xmake` | the `xmake` binary | package interoperability: `LUAMAKE_XMAKE` runs the reference binary, recorded as such |
| ttp `add_requires("tbox dev")` | a git-branch package version | an Xmake package feature LuaMake does not implement; Xmake cannot build that pin either |
| Termina / raylib | system GL/X11/xcb libraries | environment (Xmake fails too for Termina) |

When a recipe legitimately needs Xmake, the reference binary may be used and
the result is reported as interoperability, never as a native implementation.
Reimplementing Xmake's internal modules is out of scope.

## TermLib-side platform notes

| Platform | TermLib | luamake |
| --- | --- | --- |
| Linux | ✅ verified (POSIX backend, pty tests) | ✅ verified |
| macOS | 🟡 expected (POSIX backend), untested | 🟡 expected, untested |
| Windows | 🟡 plain-text fallback only (no raw mode / timed reads) | ❌ POSIX utilities assumed |
| BSD | 🟡 expected, untested | 🟡 expected, untested |

If a limitation blocks you, the honest options are a custom terminal backend
(TermLib) or a contributed toolchain/backend module - not a silent fake.
