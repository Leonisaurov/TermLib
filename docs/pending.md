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

- `document.indexed()` exists and is measured, but the Editor widget still
  stores whole lines; migrating it to the indexed document is the next step.
- Multi-cursor editing and display word-wrap are implemented; multiple
  non-contiguous selections per cursor, block (column) editing, word-aware
  wrapping and incremental highlighter invalidation are not.
- Undo is snapshot-based for the widget (full line copies); the indexed
  document has grouped root-swap undo, but the widget does not use it yet.
- 1M-line editing was measured for the storage backends, not through the
  widget; the widget benchmark covers up to a 10k-line capture.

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

- ARM64 Linux is verified under QEMU emulation only (no hardware). See
  [portability.md](portability.md).
- Android ARM64/Bionic is verified under QEMU with a statically linked
  NDK-built Lua (324 tests). The Termux app, Android runtime sandbox and a
  real device are not validated; `tools/termux-check.lua` is the reproducible
  package for a device. The AVD was not booted because the host had under
  1 GB of available RAM. GNU/Linux under proot is not accepted as Termux
  evidence.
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
