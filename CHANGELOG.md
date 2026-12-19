# Changelog

All notable changes to TermLib and luamake. The products share a repository
but keep independent versions in `src/termlib/init.lua` and
`luamake/init.lua`.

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
