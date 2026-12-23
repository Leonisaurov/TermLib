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
  diagnostics, theme, project, help, quit, and the LuaNC backend toggle.
- **Diagnostics** (F9): `file:line: message` entries parsed from build output;
  selecting one opens the file at that line.
- **LSP navigation**: completion (Ctrl-Space), hover, go-to-definition,
  references and a symbols outline of the current file (palette `symbols`),
  through the language server of the file's language.
- **Themes** (F6): default, solarized, mono - applied live.
- **Project management** (F7): switch the directory used by the explorer and
  the build commands.
- **Non-blocking builds** (F3/F4, cancel with F8): luamake runs through the
  shared process engine; the output panel updates progressively while the UI
  keeps responding.
- **LuaNC backend** (opt-in, palette `luanc-backend`): builds and runs then go
  through LuaNC (`--lua-backend=luanc --luanc=<compiler>`); the choice is saved
  with the session and toggles back to the plain Lua interpreter. The compiler
  is `$LUANC` or `bin/luanc` next to the LuaMake tree, and a missing one is
  reported, never silently skipped.
- **LOVE Native discovery** (experimental, opt-in): a project with
  `love.project.lua` or `set_framework("love")` is announced at startup, and
  the palette `love-check` runs `luamake love check`.
- **Git integration** (read-only, through the real `git` CLI): status panel
  with branch and per-file codes (Ctrl-U), diff of the current file with hunk
  navigation (Ctrl-D), file history and commit diffs (Ctrl-H). Tab titles show
  the Git code, the status bar shows the branch and the change count, and a
  file that changed on disk is flagged without ever overwriting the buffer.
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
| Ctrl-U | Git status (Enter on an entry opens its diff) |
| Ctrl-D | diff of the current file |
| Ctrl-H | history of the current file |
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

- Git support is read-only: status, diff, log and show. Nothing in Studio
  stages, commits, checks out, resets or pushes; destructive operations stay a
  deliberate user action outside the app.
- No integrated terminal emulator: the output panel shows stdout/stderr, not
  a PTY-backed terminal (running fully interactive programs inside Studio is
  therefore not supported; it is not presented as one).
- No clipboard integration (no pure-Lua system clipboard), no configurable
  keybindings.
- Syntax highlighting is provided by Studio for Lua only (the editor's
  highlighter API is generic).
- LSP features depend on the server being installed (`lua-language-server`,
  `clangd`); without it they are simply unavailable, never silently faked.
- The PTY end-to-end flow (`tests/studio_e2e.py`) covers project open,
  explorer navigation, multi-cursor editing plus undo, global search,
  completion, targets, dependency graph, a real broken build with
  diagnostics, the fix and rebuild, editing during an external run, running,
  cancelling, Git status and a diff hunk. Definition navigation and the
  symbols outline are exercised manually, not by that script yet (the symbol
  flattening has unit tests in `tests/test_studio.lua`).
