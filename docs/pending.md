# Pending work

Precise list of what is not done, partial, or unverified. Nothing here is
claimed as implemented elsewhere in the docs.

## Xmake interoperability

- External projects: **13/14** build with luamake without modifying their
  build files (all 14 build with Xmake 3.1.3 here). Only `xmake-template`
  remains: it needs the C++ modules subsystem (scanner, header units, BMI
  ordering) and a git-sourced package whose own recipe builds with Xmake.
  Table and per-project notes in [external-projects.md](external-projects.md).
- Package definitions: a subset of the Xmake package DSL is implemented.
  An API outside the subset fails with a clear diagnostic instead of being
  ignored (see the matrix in [xmake-compatibility.md](xmake-compatibility.md)).
- Git repository URLs for packages are rejected; a pinned archive is
  required.
- Only Xmake 3.1.3 was tested.

## TermLib editor

- The Editor stores its text in `document.indexed()` (persistent treap,
  4 KiB pieces, lazy line index, root-checkpoint undo); see the G6 handoff.
- Multi-cursor editing and display word-wrap are implemented; multiple
  non-contiguous selections per cursor, block (column) editing, word-aware
  wrapping and incremental highlighter invalidation are not.
- Undo is one treap-root checkpoint per step, so a snapshot never copies the
  text and a multi-cursor edit is a single step.
- The widget benchmark covers 1k to 1M lines through the public API
  (`benchmarks/editor_bench.lua`); long-run resource behaviour is covered by
  `tests/soak.lua` and the section below.

### Memory growth under sustained editing (attributed and fixed)

`tests/soak.lua` repeats real Editor operations for a fixed duration and
samples the heap after a full collection. Attribution on the pre-fix tree
(Lua 5.4, 2000-line document, seed 1234, 20 s) split the 2.87 MB of heap
growth into roughly: **2.3 MB of current-tree fragmentation** (split/merge
churn leaves one new node and piece per edit: 4520 pieces for a 100 KB
document against 27 in a fresh tree), **0.45 MB of undo roots** (200
entries), **0.17 MB of segment data and string headers**, **32 KB of
newline caches** and the rest table overhead. The append-only segment list
was a retention pin, not the dominant consumer: it kept every inserted
segment alive forever, but the segments themselves were small.

Fix (every part is bounded per call):

- pieces reference their segment table directly, so a segment is collected
  with its last live piece (the append-only list is gone);
- `checkpoint()` roots are registered weakly and
  `Document:compact_segments()` rewrites live pieces in place, merging the
  byte ranges still reachable from **any** live root (external snapshots and
  undo/redo included) and reclaiming the dead bytes of partially used
  segments;
- `Document:defrag()` coalesces the current tree one window at a time with
  canonical CHUNK pieces and fresh balancing priorities;
- the Editor bounds history by entries (200) and by bytes
  (`max_undo_bytes`, 8 MB by default). When the byte budget is exceeded the
  oldest half of the undo history is discarded first, then the oldest redo
  entries; the current text is never discarded.

Same campaign with automatic compaction (Editor default), Lua 5.4:

| Duration | Operations | Heap first -> last | Last-quarter median | RSS |
| ---: | ---: | ---: | ---: | ---: |
| 20 s | 20 400 | 1.27 -> 1.88 MB | 1.89 MB | 4.7 -> 9.3 MB |
| 60 s | 34 800 | 1.27 -> 2.00 MB | 1.95 MB | 4.7 -> 9.8 MB |

Without compaction the same 20 s campaign ends at 3.99 MB (last-quarter
median 3.93) and fails the leak threshold. A 2000-line document under a
bounded history plateaus around 2 MB of heap; unlimited snapshots or an
unbounded history still retain memory by design. RSS is higher than the Lua
heap because of allocator retention, not live Lua objects.

## luamake

- MSVC/Windows, precompiled headers, code-generation rules and several DSL
  functions remain unsupported (see the matrix). Response files are
  supported (`@file` when a command line exceeds the threshold).
- Process cancellation cannot trap SIGINT in pure Lua; descendants that
  leave the process group are outside the guarantee (documented in
  [process.md](process.md)).
- Package source builds are native luamake only up to fetch/verify/extract/
  resolve/install; recipes that invoke cmake/make/autoconf/meson are
  interoperability and are labelled as such.
- Development dependencies and optional-dependency subtree pruning are
  partial; remote repositories were verified against a local HTTP server
  and the local xmake-repo clone, not arbitrary internet mirrors.
- LuaRocks package format is documented as incompatible; no rock was
  published.

## Studio

- Global search, target inspector, dependency graph and package list are
  implemented; package install/update runs asynchronously through luamake.
- No integrated terminal emulator (the output panel is stdout/stderr and is
  presented as such).
- No clipboard, LSP, completion or configurable keybindings yet.

## Portability

- Termux on a real device is verified: Samsung SM-G781U, Android 13, arm64,
  Termux 0.119.0-beta.3, Lua 5.4.9, Clang 21.1.8: 349 passed, 0 failed and 4
  documented skips (3 C++ modules with Clang, 1 Rust without rustc), plus 4
  pty scenarios. Evidence in [portability.md](portability.md). Still open:
  the Clang C++ modules backend is not implemented; no long soak was run on
  the device.
- ARM64 Linux is verified under QEMU emulation only (no hardware). See
  [portability.md](portability.md).
- macOS, Windows, BSD: untested.
- Fengari: not run.

## Benchmarks

- Competitive luamake vs Xmake timings on the external corpus are not done.
- No long soak/leak test beyond benchmark peak RSS and pty sessions.
- No percentiles from many repetitions: document benchmarks are medians of a
  few runs on one machine.

## Distribution

- No rock was published; the `luamake` name still conflicts with an existing
  project (rename alternatives are listed in distribution.md).
