# Changelog

All notable changes to TermLib and luamake. The products share a repository
but keep independent versions in `src/termlib/init.lua` and
`luamake/init.lua`.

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
