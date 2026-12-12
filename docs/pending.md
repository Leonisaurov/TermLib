# Pending work

Precise list of what is not done, partial, or unverified. Nothing here is
claimed as implemented elsewhere in the docs.

## Done in generation 4 (for context)

- G3 checkpoint restored and 267 tests reproduced; now 289 tests on six
  interpreter families.
- Real Xmake 3.1.3 obtained, executed and used for a 47-scenario differential
  corpus (basic subset 100% equivalent).
- Unicode conformance was already official in G3 and is kept as a regression.
- Adversarial path/concurrency campaign; backslash path bug fixed.
- Document storage comparison (lines / gap buffer / piece table) measured.
- Editor: EOL preservation, atomic save, external-change detection,
  search/replace.
- LuaRocks installation verified locally.

## Xmake interoperability

- External projects: 5 authentic pinned projects were cloned and attempted,
  but none builds with Xmake 3.1.3 in this environment (old APIs, missing
  submodules, package install failures). They are recorded, not counted as
  successes. Making them build would need older Xmake versions and their
  original toolchains.
- Xmake packages and `add_packages`, `install` comparison and generated files
  during build were not exercised in the corpus.
- Only Xmake 3.1.3 was tested.

## TermLib editor

- The Editor still stores whole lines. The measured comparison is in
  benchmarks.md; the indexed hybrid (piece table + line index) is not
  implemented.
- Multi-selection / multi-cursor, word wrap and incremental highlighter
  invalidation are not implemented.
- Undo is snapshot-based (full line copies), not delta-based.
- 1M-line editing was measured for the storage backends, not through the
  widget; the widget benchmark covers up to a 10k-line capture.

## Portability

- ARM64 (Linux and Termux): not built, not executed. No ARM64 device,
  emulator or cross toolchain was set up in this session.
- macOS, Windows, BSD: untested.
- Fengari: not run.

## Packages

- Development and optional dependencies are not implemented.
- Package source builds (`on_install` of a package manifest) are not
  implemented.
- Remote repositories were verified against a local HTTP server only.
- LuaRocks package format is documented as incompatible; no rock was
  published.

## Studio

- Global project-wide search (F5 searches the current file).
- Dependency-graph and package-manager views.
- No integrated terminal emulator (the output panel is stdout/stderr and is
  presented as such).
- No clipboard, LSP, completion or multi-cursor.

## luamake

- `compile_commands.json` export is not implemented.
- MSVC/Windows, precompiled headers and several DSL functions remain
  unsupported (see the matrix).
- Process cancellation is best effort: no signal handlers, no descendant
  supervision beyond what the OS provides (documented).

## Distribution

- No rock was published; the `luamake` name still conflicts with an existing
  project (rename alternatives are listed in distribution.md).
