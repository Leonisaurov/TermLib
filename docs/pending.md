# Pending work

Precise list of what is not done, partial, or unverified. Nothing here is
claimed as implemented elsewhere in the docs.

## Verification gaps

- **Real xmake reference**: xmake was not obtained or run in this session.
  There is no differential corpus and no executed compatibility comparison;
  the matrix in [xmake-compatibility.md](xmake-compatibility.md) is based on
  documented semantics and luamake's own tests.
- **ARM64**: no device or emulator; Linux ARM64 and Android/Termux are
  untested. Cross-compilation is not presented as validated.
- **macOS / Windows / BSD**: untested (Windows is explicitly unsupported by
  luamake's POSIX assumptions; TermLib has only a plain-text fallback there).
- **Fengari**: not run (all six PUC/LuaJIT interpreters are verified).
- **Remote package repositories**: verified manually against a local
  `python3 -m http.server`, not against real internet repositories.
- **LuaRocks**: evaluated and documented, not executed or published.

## TermLib engine / widgets

- **Editor document model**: still whole lines in memory; a piece table (or
  rope/gap buffer) with a 1k/10k/100k-line benchmark is pending. The editor
  handles large files but has not been profiled.
- **Editor**: multi-cursor/multi-selection, word wrap, and incremental
  highlighter invalidation are not implemented (single selection, no wrap,
  full visible-line rehighlight).
- **DataGrid**: the Table provides virtualized display and selection; inline
  cell editing is not implemented.
- **Menús contextuales / floating windows**: `Popup` + layers cover them, but
  there is no dedicated context-menu helper beyond `Menu` inside a `Popup`.
- **TreeView/Select/etc.**: keyboard and mouse covered by tests; complex
  drag-and-drop reordering is not.
- **Terminal**: Windows backend (raw mode) not implemented; only the
  plain-text fallback exists.
- **Unicode**: grapheme segmentation is conformant for 15.1.0, but word/line
  segmentation (UAX #14/#29 word rules) and emoji presentation heuristics in
  real terminals remain approximations.
- **Images / OSC clipboard / terminal focus events**: out of scope.

## Studio

- Global project-wide search (F5 searches the current file only).
- No integrated terminal emulator: the output panel is stdout/stderr, not a
  PTY-backed terminal, and it is not presented as one.
- No clipboard, LSP, completion or multi-cursor.
- Package manager and dependency-graph views are not in the UI yet (the
  `pkg` and `graph` commands exist in luamake).

## luamake

- Full Xmake semantics for every DSL function in the matrix; `object`,
  `headeronly`, MSVC, precompiled headers, `add_packages`, `set_optimize`,
  `set_warnings`, `add_configfiles` and others are not implemented.
- Work-stealing was deliberately not implemented (a central ready queue is
  used).
- Process cancellation is best effort: no signal handlers, no descendant
  supervision (impossible in pure Lua without native help).
- Reproducible builds are only partial (debug info embeds the build path).
- Package manager: remote repositories require `curl`; dev/optional
  dependency flags and source builds of packages are not implemented yet;
  LuaRocks/xmake package formats are documented as incompatible.

## Distribution

- `luarocks make` was not run; no rock was published.
- The `luamake` name conflicts with an existing project; a rename is an
  author decision (alternatives listed in
  [distribution.md](distribution.md)).
