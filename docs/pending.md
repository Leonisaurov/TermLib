# Pending work

Precise list of what is not done, partial, or unverified. Nothing here is
claimed as implemented elsewhere in the docs.

## Recovered in generation 5

- G4 checkpoint verified again: restored in isolation, 289 tests passed.
- Process-engine race (generations-old intermittent `-1` exit) fixed with an
  atomic status publication; a second bug was found while testing the fix:
  cancellation targeted a pid that was not the session leader, so descendant
  processes could survive. `/proc` process identity and process-group
  detection fixed it; regression tests are deterministic now.
- `remove_files` is resolved relative to the including script (unblocked
  apue-xmake).
- Six-interpreter matrix re-run: 297 tests each.

## Xmake interoperability

- External projects: 8/14 build with luamake without modifying their build
  files (all 14 build with Xmake 3.1.3 here). Remaining blockers: tbox
  (`set_configvar`), template-xmake-cpp (`package()` DSL), xmake-template
  (`add_requires` configs), c-tour/raylib-xmake-starter/pybind11_xmake
  (`add_packages`). Table in [external-projects.md](external-projects.md).
- Xmake packages (`add_packages`) are not applied yet; the package manager
  exists but has no target-level integration.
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

- ARM64 Linux is verified under QEMU emulation only (no hardware). See
  [portability.md](portability.md).
- Android/Termux: no authentic validation. The SDK/NDK and an AVD exist in
  this environment; `tools/termux-check.lua` is the reproducible package for
  a real device. GNU/Linux under proot is not accepted as Termux evidence.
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
- Process cancellation cannot trap SIGINT in pure Lua; descendants that
  leave the process group are outside the guarantee (documented in
  [process.md](process.md)).

## Distribution

- No rock was published; the `luamake` name still conflicts with an existing
  project (rename alternatives are listed in distribution.md).
