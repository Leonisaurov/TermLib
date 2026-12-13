# Handoff G6

Persistent state for generation 6. Updated after every verifiable unit of
work. The source of truth for the handoff; a continuation prompt may be
older than this file.

## Current state

- Start: `8159584` (G5 final relay), clean tree, branch `main`.
- HEAD after the work below: `6d31a99` (see `git log --oneline 8159584..`.
- Active milestone: G6-P (package manager) after G6-A/E/L units.
- Checkpoints: `checkpoints/termlib-gen5-relay2.tar.gz`, 222 files,
  SHA-256 `0527364d08004cf60c25582ea7d46abe3d7e715477e42067a67c8cc0f34ce79f`
  (verified against its `.sha256` manifest).

## G6-A baseline reproduced

| Check | Result |
| --- | --- |
| Six interpreter families (5.1.5, 5.2.4, 5.3.6 built; 5.4.9, 5.5.1 system; LuaJIT) | 328 passed, 0 failed each (G5 suite) |
| ARM64 Linux glibc under QEMU (Lua 5.3.6) | 328 passed, 0 failed |
| Android ARM64 Bionic under QEMU (NDK Lua 5.4.9) | 328 passed, 0 failed |
| Real PTY scenarios | 4 passed |
| Differential corpus (self-authored) | basic 41/41, advanced 5/6, legacy external 0/5 |
| External corpus (14 authentic projects) | Xmake 14/14, luamake 13/14, equivalent 13/14 |

The current suite is now **339 tests** (G6 added editor indexed-storage,
generator and C++ module tests) and passes on all six families.

## G6-E (indexed editor) - done

- `Editor` stores its text in `document.indexed()`; cursors stay in
  (line, grapheme column) and byte offsets are derived explicitly.
- Undo is one treap-root checkpoint per step (`checkpoint`/`restore`), so a
  snapshot never copies the text; multi-cursor edits are one step.
- `document_indexed` pieces are capped at 4 KiB, each with a lazy newline
  index; inserted text lives in append-only segments instead of one growing
  string. This fixed real O(n) line lookups.
- `tests/fuzz_editor.lua`: reproducible seeds over edits, moves, selections,
  multi-cursor inserts, undo/redo and Unicode, compared with a plain-string
  model; failures preserved under `build/fuzz-editor-failures/`.
- `benchmarks/editor_bench.lua` measures the widget itself.

Through the real widget (Lua 5.5, x86_64), G5 editor vs G6 editor:

| lines | open G5 | open G6 | edit+undo G5 | edit+undo G6 | save G5 | save G6 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1k | 0.0056 | 0.0014 | 0.0002 | 0.0002 | 0.0039 | 0.0001 |
| 10k | 0.0546 | 0.0139 | 0.0012 | 0.0002 | 0.0375 | 0.0012 |
| 100k | 0.5485 | 0.1427 | 0.0125 | 0.0002 | 0.3509 | 0.0166 |

G6 at 1M lines: open 1.51 s, draw 8 ms, edit+undo 0.4 ms, search 68 ms,
scroll 1 ms, save 0.19 s, Lua heap 64 MB, peak RSS 264 MB.

## G6-L (Xmake compatibility) - partial

- Git-sourced packages: clone, pinned ref/commit, commit recorded in the
  package metadata and lockfile; lockfile commit is checked out on reuse.
- `package.tools.xmake` interoperability implemented and recorded as an
  external engine (a package recipe delegating to Xmake is interoperability,
  like the CMake recipes).
- Dotted module resolution (`actions.configure` as a function inside
  `actions.lua`) and module-name hooks for `on_config`/`after_build`/`on_run`.
- Code generators (`add_generator`) with declared inputs/outputs, content
  invalidation, ordering, compile_commands integration and failure cleanup.
- C++ modules for GCC interface units (topological order, BMI cache,
  importer invalidation); Clang is rejected with a diagnostic.
- `xmake-template` now builds its git/Xmake package and loads its modules,
  then blocks on `import('core.project.config')` and the rest of Xmake's
  target API. It stays the one incompatible project (13/14) and is
  timeboxed, as agreed in the G6 brief.

## Decisions

- Keep G5 (`8159584`) as the stable baseline; all G6 work is small commits on
  top, with checkpoints before risky milestones.
- The Editor keeps its public API (line/grapheme coordinates) while the
  storage changes; `self.lines` is gone (it was internal; no caller outside
  the widget used it).
- Generated sources are literal `add_files` entries declared by a generator;
  missing explicit files are still dropped otherwise.
- C++ modules support is a documented GCC subset, not a claim of full
  toolchain coverage.

## Next concrete action

1. G6-P: package manager audit (reproducibility, security, offline flows)
   with tests and a documented trust model.
2. Then G6-SDK/G6-I (extensibility, Studio LSP), G6-X, G6-T, G6-B/Q.
