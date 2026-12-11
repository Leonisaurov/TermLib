# TermLib Studio

![Studio capture](captures/studio-start.png)

TermLib Studio is a small IDE built **exclusively on TermLib's public API**
(`require("termlib")` and its widgets). It exercises the framework the way a
real application would and was used to find and fix framework-level problems.

## Features

- **File explorer** with directory navigation and hidden-file toggle.
- **Multiple tabs**: every opened file gets an editor tab; the tab bar
  switches between them.
- **Code editor**: line numbers, Lua syntax highlighting, selection,
  undo/redo, multi-line editing, grapheme-aware cursor movement.
- **Resizable panels**: drag the vertical divider (explorer ↔ editor) or the
  horizontal one (editor ↔ output), or focus a divider and use the arrows.
- **Menus** in the top bar (mouse or hotkeys).
- **Search** across the current file (F5), selecting the first match.
- **Themes** (F6): default, solarized, mono - the whole UI updates live.
- **Project management** (F7): switch the project directory used by the
  explorer and the build commands.
- **Build and run through luamake** (F3/F4): the output panel shows the real
  command and its output, including compiler errors.
- **Status bar** with project, modified marker, theme and cursor position.

## Keys

| Key | Action |
| --- | --- |
| F1 | help |
| F2 / Ctrl-S | save the current file |
| F3 | `luamake build` |
| F4 | `luamake run studio` |
| F5 | search |
| F6 | cycle theme |
| F7 | project directory |
| Ctrl-Q / Ctrl-C | quit |
| Tab / Shift-Tab | move focus |
| Arrows / Home / End / PgUp / PgDn | navigate the focused widget |

## Captures

Real frames recorded with `tools/capture.lua` from an actual Studio run
(headless backend, scripted keys) and rendered by `tools/frames_to_gif.py`:

- [studio.gif](captures/studio.gif) - help dialog, search, theme change, quit
- [studio-start.png](captures/studio-start.png), [studio-end.png](captures/studio-end.png)
- [hello.gif](captures/hello.gif) - the hello example
- Raw text frames: `docs/captures/*.frames`

## Architecture

`studio/main.lua` finds the project root and runs `studio/app.lua`:

- `SplitPane` (row) → explorer | `SplitPane` (column) → `Tabs` / output.
- One `Editor` per opened file, kept in `Tabs` pages.
- `FileExplorer` opens files into tabs; `Dialog` + `Input` implement search and
  project switching; `Markdown` renders the help; `Popup`/layers implement
  overlays.
- Build commands go through `io.popen` (blocking, so the UI pauses during a
  build - a documented limitation, not a fake async implementation).

Everything is plain Lua; no special Studio-only behaviour was added to the
framework. The framework fixes that resulted from building it (multi-level
widget inheritance, opaque popups/dialogs, tab removal) are in the library,
benefiting every app.

## Limitations

- Builds are synchronous; the UI freezes while luamake runs.
- No clipboard integration (no pure-Lua system clipboard), no LSP, no
  autocompletion, no multi-cursor.
- Syntax highlighting is provided by Studio for Lua only (the editor's
  highlighter API is generic).
- Large files are edited as whole buffers; there is no piece table.
