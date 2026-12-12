# TermLib Studio

![Studio capture](captures/studio-start.png)

TermLib Studio is a small IDE built **exclusively on TermLib's public API**.
It exercises the framework like a real application and was used to find and
fix framework-level problems.

## Features

- **Project explorer** with directory navigation and hidden-file toggle.
- **Multiple tabs**: one editor per opened file; the tab bar switches.
- **Code editor**: line numbers, Lua syntax highlighting, selection,
  undo/redo, multi-line editing, grapheme-aware cursor movement.
- **Resizable panels**: drag the dividers (or focus one and use the arrows).
- **Menus** in the top bar (mouse or hotkeys).
- **Search** in the current file (F5), selecting the first match.
- **Global command palette** (Ctrl-P): save, build, run, stop, search,
  diagnostics, theme, project, help, quit.
- **Diagnostics** (F9): `file:line: message` entries parsed from build output;
  selecting one opens the file at that line.
- **Themes** (F6): default, solarized, mono - applied live.
- **Project management** (F7): switch the directory used by the explorer and
  the build commands.
- **Non-blocking builds** (F3/F4, cancel with F8): luamake runs through the
  shared process engine; the output panel updates progressively while the UI
  keeps responding.
- **Status bar** with project, modified marker, theme and cursor position.

## Keys

| Key | Action |
| --- | --- |
| F1 | help |
| F2 / Ctrl-S | save the current file |
| F3 | `luamake build` (asynchronous) |
| F4 | `luamake run hello` (asynchronous) |
| F5 | search in the current file |
| F6 | cycle theme |
| F7 | project directory |
| F8 | cancel the running build |
| F9 | diagnostics list |
| Ctrl-P | command palette |
| Ctrl-Q / Ctrl-C | quit |
| Tab / Shift-Tab | move focus |
| Arrows / Home / End / PgUp / PgDn | navigate the focused widget |

## Builds do not block the UI

`run_luamake` starts the command with `shared.process` and polls it from an
`app:every` timer. Output is appended progressively into the output panel;
the event loop keeps processing keys. F8 sends a best-effort cancellation
(see the documented limits of process cancellation in the architecture doc).

The GIF in `captures/studio.gif` shows the help dialog, search, theme change
and an asynchronous build.

## Captures

Real frames recorded with `tools/capture.lua` from actual runs (headless
backend, scripted keys) and rendered by `tools/frames_to_gif.py`:

- [studio.gif](captures/studio.gif)
- [studio-start.png](captures/studio-start.png), [studio-end.png](captures/studio-end.png)
- Raw text frames: `docs/captures/studio.frames`

Other applications captured the same way:

- [filemanager.gif](captures/filemanager.gif) - dual-pane file manager
- [dashboard.gif](captures/dashboard.gif) - metrics dashboard
- [editor_large.gif](captures/editor_large.gif) - 10 000-line document editing
- [hello.gif](captures/hello.gif) - the hello example

## Architecture

`studio/main.lua` locates the project root and runs `studio/app.lua`:

- `SplitPane` (row) → explorer | `SplitPane` (column) → `Tabs` / output.
- One `Editor` per opened file, stored as `Tabs` pages.
- `FileExplorer` opens files; `Dialog` + `Input` + `List` implement search,
  the palette, diagnostics and project switching; `Markdown` renders help;
  `Popup`/layers implement overlays.
- All UI comes from TermLib's public API; process execution comes from the
  shared engine.

Building Studio found several framework bugs that were fixed in the library:
multi-level widget inheritance, opaque popups/dialogs, tab removal,
ScrollView performance and the `tui.input` namespace collision.

## Limitations

- No integrated terminal emulator: the output panel shows stdout/stderr, not
  a PTY-backed terminal (running fully interactive programs inside Studio is
  therefore not supported; it is not presented as one).
- No clipboard integration (no pure-Lua system clipboard), no LSP, no
  autocompletion, no multi-cursor.
- Syntax highlighting is provided by Studio for Lua only (the editor's
  highlighter API is generic).
- The editor keeps whole lines in memory (no piece table yet - see
  [pending.md](pending.md)).
