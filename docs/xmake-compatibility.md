# Xmake compatibility matrix

luamake executes `xmake.lua`-style scripts, but it is its own build tool: it
does not embed xmake and does not implement every xmake feature.

**Important:** real xmake was not obtained or run in this session, so no
differential test against xmake was executed. (Network access was available,
but installing and validating xmake plus a differential corpus is still a
pending item - see [pending.md](pending.md).) This matrix is derived from
xmake's documented semantics and from what luamake actually implements and
tests (`tests/test_luamake.lua`, `tests/test_native.lua`,
`tests/test_package.lua`). Statuses marked as verified refer to luamake's own
tests, not to a comparison with xmake.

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
| Per-OS/arch configuration | ✅ | plain Lua `if` in `xmake.lua` |
| `set_configvar`, `add_configfiles` | ⬜ | clear diagnostic |
| `set_policy` | ⬜ | clear diagnostic |

## Targets

| Feature | Status | Notes |
| --- | --- | --- |
| `target` | ✅ | duplicate names rejected |
| `set_kind("binary"/"static"/"shared"/"phony")` | ✅ | native or Lua depending on source extensions |
| `set_kind("bundle")`, `set_kind("test")` | ✅ | luamake Lua-specific extensions |
| `set_kind("object"/"headeronly"/... )` | ❌ | rejected with the list of supported kinds |
| `add_files`, `remove_files` | ✅ | globs |
| `add_deps` | ✅ | build order, cycle detection, native library linkage |
| `add_rules` | 🟡 | simplified rule model (`on_build_file`, `on_link`, `set_extensions`) |
| `set_basedir`, `set_outputdir`, `set_entryfile`, `set_entrymodule`, `set_default` | ✅ | |
| `set_targetdir`, `set_objectdir`, `set_dependir` | ⬜ | clear diagnostic |
| `add_includedirs`, `add_defines`, `add_cflags`, `add_cxxflags`, `add_ldflags`, `add_links`, `add_linkdirs` | ✅ | |
| `add_syslinks` | 🟡 | mapped to `-l` (same on glibc) |
| `add_frameworks` | ⬜ | macOS-only in xmake; clear diagnostic |
| `add_vectorexts` | ⬜ | clear diagnostic |
| `set_toolchains("gcc"/"clang")` | ✅ | also `set_toolchain` |
| `set_toolchains` (cross/MSVC/others) | ❌ | only gcc/clang; other names rejected |
| `set_toolset` | ⬜ | clear diagnostic |
| `set_languages` (target) | 🟡 | C/C++ standard only |

## Hooks

| Hook | Status |
| --- | --- |
| `on_run`, `on_build`, `before_build`, `after_build`, `before_run`, `after_run` | ✅ |
| `on_config`, `on_link`, `on_install`, `on_clean` | ✅ (target level) |
| `on_load`, `on_prepare`, `on_uninstall`, `before_link`, `after_link`, `before_clean`, `after_clean` | ⬜ (clear diagnostic) |

## Rules

| Feature | Status | Notes |
| --- | --- | --- |
| `rule(name)` + `set_extensions` + `on_build_file` + `on_link` | 🟡 | hooks run before the default file build; `on_build_file` cannot replace the compilation step |
| Built-in xmake rules | ⬜ | none are provided |

## Packages

| Feature | Status | Notes |
| --- | --- | --- |
| `add_requires("name constraint")` | ✅ | own manifest format |
| `add_requires` with `configs` | ❌ | clear diagnostic |
| `add_repositories` | ✅ | local dir, `file://`, `http(s)://` with `index.lua` |
| `add_packages` | ⬜ | clear diagnostic |
| `add_find_package` | ⬜ | clear diagnostic |
| xmake-repo package format | ❌ | incompatible format (evaluated, not adopted) |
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
| Process timeouts / cancellation | 🟡 | poll-based; cancellation is best effort and cannot supervise descendants |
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

## TermLib-side platform notes

| Platform | TermLib | luamake |
| --- | --- | --- |
| Linux | ✅ verified (POSIX backend, pty tests) | ✅ verified |
| macOS | 🟡 expected (POSIX backend), untested | 🟡 expected, untested |
| Windows | 🟡 plain-text fallback only (no raw mode / timed reads) | ❌ POSIX utilities assumed |
| BSD | 🟡 expected, untested | 🟡 expected, untested |

If a limitation blocks you, the honest options are a custom terminal backend
(TermLib) or a contributed toolchain/backend module - not a silent fake.
