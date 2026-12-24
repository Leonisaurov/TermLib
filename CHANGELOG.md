# Changelog

All notable changes to TermLib and luamake. The products share a repository
but keep independent versions in `src/termlib/init.lua` and
`luamake/init.lua`.

## Product Engineering integration (0.5.0-dev, `integration/g10-luanc`)

- Integrated the validated Product Engineering candidate (`feat/product-engineering`
  `2c3eefa`, code `7a86ef0`) by merge `0653e01`; compiler subtree/ABI remains
  DYNABI 6 (`luanc-dynamic-6`, runtime `e15efcb726b4e995`, header
  `ce4f032c1d64eb6c`).
- **TermLib/LuaMake/Studio performance and workflows:** linear input parsing,
  Unicode/screen fast paths, bounded Unicode caches, reused screen cells,
  single-pass LuaMake hashing/depfile/tokenizer and lower no-op/process/idle
  overhead; 45 product budgets enforced by `tools/check_product_budgets.py`;
  Studio OSC 52 clipboard copy (opt-in/deny by default) and job termination on
  cancel/quit; no integrated PTY terminal.
- **Reference applications:** `examples/reference/greeter` and `tasks`
  (TermLib + LuaMake + TUI/CLI/tests/package/relocation, optional experimental
  LuaNC backend) exercised by `tests/reference_apps.py` and CI.
- **Transactional installers:** Lua `tools/dist_install.lua` and native C
  `tools/native_install.c` install/upgrade/uninstall with POSIX-rename
  staging/rollback journals, crash recovery (`recover PREFIX`), unmanaged-file
  preservation, manifest path confinement, prefix/package locks and concurrent
  safety; covered by the Lua suite, `tests/dist_product.py` and
  `tests/native_install_check.py`.
- **Reproducible distribution:** source archives exclude nested
  `build/`, `.luamake/`, `.xmake/`, `__pycache__`, bytecode and generated
  `compile_commands.json` (`3e18505`), normalize tar metadata/modes across
  caller umasks, verify manifests and stay byte-identical before/after
  reference-app and budget checks. Exact clean-tree hashes are in
  `PRODUCT_PROVENANCE.md`.
- **Docs/scope:** added `RELEASE_READINESS.md`, updated `INTEGRATION_LEDGER.md`,
  Q13 handoff, security boundaries and product docs; historical Q9/Q11/Q12
  verdicts are unchanged and Strict LuaNC AOT/Native Dynamic remain rejected;
  LÖVE Android remains an unintegrated experimental candidate. Q13
  independent product validation is pending; no merge to `main`, tag or
  release.

## Generation 11 (integration branch `integration/g10-luanc`, PR #1)

### Integration

- LuaNC G6 `82073ee` merged (dynamic `package.path`, PTY harness,
  `luanc-run`); G7 `f449d3c` merged at `1924881` only after its own CI turned
  green (io.read semantics, native PTY suite, extended contract).
- The native contract tolerates no failure: conventional, native, native with
  the LuaNC backend and native with every interpreter masked each run exactly
  22 checks with exit 0 (g10 run 50773221605).
- QA-001 fixed: `pairs` wrote a third `__pairs` result into a 2-slot buffer
  (stack smashing); Lua 5.4 still honours `__pairs`, so it is kept, with a
  differential case.
- Studio E2E: the intermittent final Ctrl-Q failure was a race (PTY EOF on
  terminal close happens before the LSP shutdown); the test waits for the
  process, bounded by its stage timeout, and dumps `/proc` state, children,
  the final screen and stage times on failure.

### luamake

- Package scripts get Xmake-compatible version objects (`version():ge/lt/...`
  with string forwarding), `wprint`, `has_tool`, `gitref`, `addenv`,
  `scriptdir`, `os.trycp`, a non-erroring `os.tryrm` and `os.tmpfile`.
- `on_load` runs during resolution (cached across backtracking) and before
  install; `package:dep(name):fetch()` receives the manifests of packages
  already installed in the graph, with absolute paths and library files.
- `add_deps("x", {configs = ...})` keeps the options attached; configs asked
  for by a later requirement are merged into an already resolved package.
- `add_extsources` finds an installed system package through pkg-config.
- URL handling: every declared URL is tried when a mirror is dead, and
  `$(version)` uses the real version of an alias-namespaced entry
  (`xorg:2023.2` -> `2023.2`) paired with that alias' hash; URL version
  functions receive a version object.
- `b2.install` builds Boost with its own b2; `b2.load` is a shim because the
  installed prefix is scanned for the real libraries.
- CMake package builds get `CMAKE_PREFIX_PATH` with their dependency
  prefixes.
- Non-semver version tags (a git branch such as `dev`) match literally
  instead of raising "invalid version".

### Distribution

- TermLib Native now ships `bin/luanc-run`, the six natively compiled
  applications, its own installer/uninstaller (`share/luamake-native/
  dist.lua`), the LuaNC runtime and the LuaMake sources. `tools/
  dist_native_check.sh` (its own CI job) restores, relocates and uses it with
  every Lua interpreter masked, then uninstalls it completely.

## Generation 10 (integration branch `integration/g10-luanc`)

### Integration

- LuaNC G5 checkpoint `34a754e` merged as 183 added files (no existing file
  changed by the compiler branch).
- The LuaNC backend is explicit: `--lua-backend=lua|luajit|luanc`,
  `--luanc[=PATH]`, `--luanc-opt`, `--luanc-aot`, `--luanc-root` and the
  per-target `set_lua_backend`. The compiler is invoked as a structured argv
  list and its version probe is a path-free cache identity; Lua and LuaJIT
  remain the default.
- Lua targets under the LuaNC backend generate a multi-root project manifest
  and run `luanc build` (the CLI accepts one `--root`; a manifest names the
  project and every package root), then execute the produced artifact with
  the target's run arguments.
- A native LuaMake re-executes itself with `--run-script` to run Lua
  subprocesses (package install driver, Lua launchers) instead of assuming an
  interpreter on `PATH`.
- `tools/g10_native_contract.lua` builds the LuaNC CLI and LuaMake natively
  and runs `tests/luanc_contract.lua` through four launch mechanisms; the
  LuaNC-backend run passes all 22 checks, the plain native run fails only the
  two dynamic-require checks blocked by L-007.
- `tests/luanc_contract.lua` accepts `LUAMAKE_FLAGS` and `LUAMAKE_LAUNCHER`
  so the same expectations run against another launcher or backend.

### luamake

- Package definitions: `includes()` helper files, `add_patches` (version
  selector, SHA-256, applied with `patch -p1`), URL-attached option tables
  (`add_urls(url, {version = fn})`), alias-namespaced versions paired with
  their URL (`cmake:1.93.0`), `package:debug()`, `os.scriptdir()`.
- `set_group` is recorded; `before_link`/`after_link` hooks run around the
  link task.
- The early Lua syntax check does not report a LuaNC `semantic:` resolution
  error as a syntax error (the file parsed; the real build has the roots).

### LuaNC (reconciled in the integration tree)

- The dynamic loader rewrote a shebang as `-#!`, which is not valid Lua; it
  now rewrites the line as a same-length comment.
- The native runtime was found to spin on `io.stdin:read(1)` in a terminal
  (2.86 s CPU in 3 s, no key ever terminates a native TUI); recorded as a
  runtime I/O gap, not declared fixed.

### Applications

- Entry scripts use `(package.path or "")`; the native runtime has no search
  path (L007). All six applications compile natively and render on a PTY;
  none exits on a key yet because of the runtime I/O gap above.

### Distribution and CI

- `.github/workflows/g10.yml`: native contract, distribution restore and ten
  repeated Studio E2E runs for the intermittent failure research.
- `tools/g10_native_apps.lua`: native compile + real PTY smoke of the six
  applications.
- `docs/G10_SECURITY_AUDIT.md`: data/scripts separation, cache identity and
  integrity, remote authenticity, paths, permissions and native modules.

## Generation 9 (0.5.0-dev) - candidate

### luamake

- Xmake compatibility, driven by authentic projects from the external
  corpus: rule- and target-level `on_load` hooks, `is_host()`/`is_cross()`,
  `os.is_file()`/`os.is_dir()` (both spellings), builtin-variable expansion
  (`$(projectdir)`, `$(builddir)`, ...) in flags, defines, link settings and
  target settings, exact library file names in `add_links` (`libfoo.so`
  becomes `-l:libfoo.so`, as the reference Xmake does), `set_installdir()`
  honoured by install/uninstall, `before_install`/`after_install` hooks,
  wildcard expansion in `os.cp`/`os.mv`/`os.rm` (package recipes copy
  `*.h`), and a project with no targets is a successful no-op like Xmake
  instead of an error.
- File globbing walks only the pattern's literal directory prefix instead of
  the whole tree. Loading the TermLib project went from 5.2 s to 2.5 ms
  (the build directory was being listed for every `src/**.lua` pattern).
- `luamake/evaluator.lua`: `load_data` chose its loading path by
  `loadstring`, which Lua 5.2 still ships without `setfenv`; serialized data
  ran in the global environment on 5.2. The capability test is now
  `setfenv`, so 5.2 uses `load(text, name, "t", env)`. Found by the
  six-family matrix, not by a historical run.
- Package sandbox: `is_host()` is truthful instead of always false, and
  `os.cp`/`os.mv`/`os.rm` share the wildcard semantics with the project
  environment (`luamake/osops.lua`).

### TermLib

- Editor: in-place replace-all and multiple selections (all occurrences,
  multiple cursors, rectangular selection).

### Studio

- Configurable keybindings, persisted panel layout, and recovery of unsaved
  buffers after a crash.

### Infrastructure

- External corpus consolidated across campaigns by repository and commit
  (`tools/corpus_consolidate.lua`); no denominator is summed across
  campaigns with different conditions. The union of repositories that the
  reference Xmake built at least once reaches 30, the acquisition goal; it
  is a coverage count, not an equivalence rate.
- The G9 CI campaign (run 50599035585, 93 authentic projects in 4 shards)
  reported 3 equivalent builds, 7 incompatibilities and 0 missing clones or
  checkout mismatches. The 7 incompatibilities were each re-run selectively
  after the fixes above (5 full equivalent pairs, plus the LightUSD and cpu_offline_renderer luamake builds).
- `tests/luanc_contract.lua`: a reusable 22-check functional contract for
  the LuaNC agent (load, includes, hooks, build, run, test, install and
  uninstall, packages, dependency resolution, incremental builds).
- Distribution candidate 0.5.0-dev: TermLib archive (376 files) and luamake
  archive (73 files) with per-file SHA-256 manifests, install/uninstall and
  restore verification.

## Generation 8 (0.4.0) - unreleased candidate

### luamake

- Portable object-cache keys (`--objcache-portable`): paths under the project
  root are normalized to `P/<relative>`, absolute project paths in flags and
  environment values are rewritten the same way, the compiler is identified
  by family, resolved name, target triple and version instead of its absolute
  path, and debug builds pass `-ffile-prefix-map` when the toolchain supports
  it. Independent checkouts can share artifacts without sharing a working
  directory. The conservative key stays the default.
- Optional remote object cache (`--remote-cache=URL`): immutable envelopes
  keyed by the exact action identity, an index per approximate key, a
  directory transport (atomic rename) and HTTP through curl (GET/PUT).
  Downloads are validated (identity, sizes, rolling hash, SHA-256) before
  entering the local cache; integrity is not authenticity; failures are
  counted and never fail the build; offline, read-only, timeouts, size limits
  and transfer metrics are supported.
- C++ modules with two real backends selected by a compile probe: GCC
  (`-fmodules-ts`) and Clang (explicit PCM per interface through
  `--precompile`, objects from the PCM, transitive `-fmodule-file` closure,
  partitions). Interface changes invalidate importers; corrupted PCMs are
  rebuilt.
- Package manager: per-entry locks for downloads and installs in a shared
  cache (stale locks reclaimed safely), `install` honours the requested
  targets and never installs test targets, optional requirements are per
  requirement, `pkg update` no longer deletes the lockfile before resolving,
  and failed resolutions name the package whose constraints conflict.
- Xmake DSL: `target_end()`, `add_vectorexts()` with per-architecture flag
  mapping, `target:add()` value kinds, and language-standard names are
  filtered exactly like the reference Xmake.
- Module directories may be absolute, extension modules may `return` a
  table, and `import('core.project.config')`-style Xmake internals are still
  rejected with a clear diagnostic.

### TermLib

- Reusable components: `termlib.async` (background jobs, streaming output,
  bounded capture, process-group cancellation), virtualized `DataGrid` and
  `VirtualList`, lazy `TreeView` children, `Form`, `Dock`, `ContextMenu`,
  `Notifications`, `FilePicker` and `DiffView`.
- `unicode.sanitize`: the shared guard that makes terminal control
  characters from untrusted text visible (VirtualList, DataGrid, List).
- `theme.high_contrast()`: every role covered, focus and selection states
  carry underline or reverse video instead of color alone.
- Studio: per-project persistent session and settings (open files, active
  tab, cursors, theme), stored safely and written atomically.

### Applications (same distribution)

- DB Explorer: SQLite through its CLI, exact value fidelity, read-only
  enforced by SQLite (exports included), virtualized grid with on-demand
  pages, filters, sorting, SQL editor with write confirmation, history,
  schema, row inspector and exports.
- Log Viewer: sparse on-demand index, incremental follow with
  rotation/truncation detection, combinable filters, JSON Lines, search
  highlight/navigation, bookmarks and consistent chunked exports, all
  memory-bounded.
- Package repository: author tools (validate, deps, pack) and an automated
  12-step demonstration over a local HTTP repository.

## Generation 7

### luamake

- Content-addressed object cache (`luamake/objcache.lua`, `--objcache`):
  exact action identity, atomic publication, inert metadata, optional SHA-256
  integrity, LRU budget, `luamake cache stats|list|verify|clean|prune`.
- Extension manifests (`luamake.extension`) validated at project load,
  including providers and dependency cycles.

### TermLib

- `termlib.plugin`: extension registry with version constraints,
  dependency-ordered lifecycle and dispose.
- Widget resource ownership (`Widget:own`, `destroy`, `clear(true)`),
  deterministic release in reverse order.
- Indexed-document transactions with rollback and nested savepoints.
- `CommandPalette` widget over the command registry.

### Infrastructure

- `tools/checkpoint.sh`, regenerated rockspec, isolated install/uninstall
  verification, adversarial cache audits.

## Generation 6

### TermLib

- Indexed document (persistent treap, lazy line index, root-checkpoint undo),
  incremental compaction, bounded undo history, multi-cursor editing,
  display word-wrap, LSP client, Studio IDE (global search, target inspector,
  dependency graph, package list, read-only Git integration).

### luamake

- Incremental build engine, parallel scheduler, package manager with
  lockfiles and offline mode, SHA-256, semver, archive verification.

## Earlier generations

Generations 1-5 built the foundation: screen buffer and diff renderer,
Unicode 15.1 text handling, widgets and layout engine, input parser,
reactive state, process engine, POSIX/headless backends, and the first
Xmake-compatible build engine. Checkpoints for every generation live under
`checkpoints/` with their manifests.
