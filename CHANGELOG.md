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

### TermLib

- Version 0.4.0 of the distribution candidate; no framework API change in
  this entry.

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
