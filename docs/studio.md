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
- **Global command palette** (Ctrl-P): save, copy, build, run, test, stop,
  search, diagnostics, theme, project, new-project, help, quit, and the
  LuaNC backend toggle. `copy` (also Alt-C) copies the current selection or
  line through TermLib's opt-in OSC 52 clipboard (`TERMLIB_OSC52=allow`;
  denied by default); paste uses the terminal's bracketed paste. `new-project` creates a conventional Lua project with
  `luamake init`'s template and opens its `main.lua`; `test` runs the project
  tests asynchronously. **Run (F4)** asks LuaMake's `inspect.default_run`
  which binary target to run (never a hard-coded target name).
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
- **LOVE Native lifecycle** (experimental, opt-in): a project with
  `love.project.lua` or `set_framework("love")` is announced at startup.
  Palette actions: `love-new` (create a template project, engine/SDK paths
  preconfigured), `love-configure` (engine source, SDK directory, build
  directory in `xmake.lua`), `love-check` (full validation and ABI identity),
  `love-build`, `love-run`, `love-package` and `love-stop` (F8 cancels).
  Generic Build/Run (F3/F4) route LOVE projects to `luamake love build` /
  `love run` and never pass conventional backend flags to them; build
  progress, cancellation, output states and diagnostics (`file:line` from
  `love check` with absolute paths) use the shared build pipeline.
- **Git integration** (read-only, through the real `git` CLI): status panel
  with branch and per-file codes (Ctrl-U), diff of the current file with hunk
  navigation (Ctrl-D), file history and commit diffs (Ctrl-H). Tab titles show
  the Git code, the status bar shows the branch and the change count, and a
  file that changed on disk is flagged without ever overwriting the buffer.
- **Status bar** with project, modified marker, theme and cursor position;
  it is only invalidated when its text actually changes (no idle repaint).
  Git status and external-file checks poll every 5 s (and a non-repository is
  detected once and then skipped), so an idle Studio spawns no git process and
  spends no time redrawing the status line.

## Keys

| Key | Action |
| --- | --- |
| F1 | help |
| F2 / Ctrl-S | save the current file |
| Alt-C | copy the selection or current line with OSC 52 (policy: opt-in) |
| F3 | `luamake build` (or `luamake love build` in a LOVE project), asynchronous |
| F4 | `luamake run` for the project's default binary target (or `luamake love run` in a LOVE project), asynchronous |
| F5 | search in the current file |
| F6 | cycle theme |
| F7 | project directory |
| F8 | cancel the running build |
| F9 | diagnostics list (Enter opens the file at the line) |
| Shift-F9 / Alt-Shift-F9 | next / previous diagnostic (wraps, no dialog) |
| F10 | LSP hover |
| F11 | fold / unfold the block at the cursor |
| F12 / Shift-F12 | LSP definition / references |
| Ctrl-Space | LSP completion |
| Alt-O | symbols outline of the current file |
| Ctrl-R | restart the language server |
| Ctrl-F | global search across the project |
| Ctrl-T | target inspector |
| Ctrl-G | dependency graph |
| Ctrl-K | package list (lockfile view) |
| Ctrl-B | bookmark the current line |
| Ctrl-N / Ctrl-Shift-N | next / previous bookmark |
| Ctrl-Shift-L | select every occurrence of the selection / word |
| Ctrl-U | Git status (Enter on an entry opens its diff) |
| Ctrl-D / Ctrl-Shift-D | next occurrence (editor) / diff of the current file |
| Ctrl-H | history of the current file |
| Ctrl-P | command palette |
| Ctrl-Q / Ctrl-C | quit |
| Tab / Shift-Tab | move focus |
| Arrows / Home / End / PgUp / PgDn | navigate the focused widget |

Every default chord is listed in the Studio help (F1) and can be rebound per
project in `.luamake/studio.lua` (`keys = { build = "f5" }`); the palette lists
every action including `luanc-backend`, `symbols`, `love-new`, `love-configure`,
`love-check`, `love-build`, `love-run`, `love-package`, `love-stop`,
`diagnostic-next` and `diagnostic-prev`.

## Builds do not block the UI

`run_luamake` starts the command with `shared.process` and polls it from an
`app:every` timer. Output is appended progressively into the output panel,
and the panel is only rewritten when the text really changed; the event loop
keeps processing keys. The output title and the status bar show the running
task with elapsed seconds and output lines, then whether it exited with a
code or was cancelled (a cancelled job is never reported as a successful
build, whatever exit status the killed process produced). F8 sends a best-effort
cancellation (see the documented limits of process cancellation in the
architecture doc). Quitting Studio kills and cleans any active build/run/git
job instead of leaving a child process behind.

The workspace state (tabs, cursors, folds, bookmarks, layout, backend, keys)
is written with the drafts every five seconds and again on a clean exit, so
a crash loses at most a few seconds.

Global search streams the file list and scans a few files per timer tick
(`find` runs as a job, never a synchronous walk); the dialog title shows the
live match count, `Ignore case` is a checkbox in the dialog, and the match
limit is 300. The same pure helpers live in `studio/search.lua`,
`studio/symbols.lua`, `studio/diagnostics.lua` and `studio/buildstate.lua`,
with unit tests in `tests/test_studio.lua`.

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

## Terminal and clipboard evaluation

Clipboard: TermLib already exposes a capability-gated OSC 52 write
(`App:copy`, `termlib.caps.osc52` deny by default, opt-in with
`TERMLIB_OSC52=allow`) and bracketed paste is parsed into `paste` events with
widget paste handlers. Studio wires `Alt-C`/palette `copy` to the selection
or current line and reports when the policy denies the write. There is no
system clipboard **read** (no portable pure-Lua API without spawning a helper
or adding a native dependency), so paste remains the terminal's own paste
key/bracketed paste. This adds no dependency and keeps portability.

PTY terminal: pure Lua has no `forkpty`/`ioctl`; a PTY-backed terminal would
need either an external helper (`script(1)`/`socat`, whose flags differ between
GNU/BSD/BusyBox and which is absent on some Termux/stripped systems and absent
on Windows) plus a terminal emulator (ANSI screen state machine), or a native
dependency. Neither is justified for the conventional zero-dependency product.
Decision: keep the shared-process output panel (progressive output, bounded
memory, reliable cancellation, diagnostics) and evaluate a PTY adapter as an
optional future capability only if a portable, dependency-free mechanism is
selected. Interactive full-screen programs stay outside Studio today.

## Limitations

- Git support is read-only: status, diff, log and show. Nothing in Studio
  stages, commits, checks out, resets or pushes; destructive operations stay a
  deliberate user action outside the app.
- No integrated PTY terminal emulator: the output panel shows stdout/stderr,
  not a PTY-backed terminal (see the evaluation above); interactive
  full-screen programs inside Studio are not supported.
- Clipboard write is OSC 52 opt-in only (deny by default, disabled in some
  terminals); there is no system clipboard read.
- Keybindings are configurable per project in `.luamake/studio.lua`; the
  editor/context shortcuts are fixed and listed in the help dialog.
- Syntax highlighting is provided by Studio for Lua only (the editor's
  highlighter API is generic).
- LSP features depend on the server being installed (`lua-language-server`,
  `clangd`); without it they are simply unavailable, never silently faked.
- `tests/studio_love_e2e.py` drives the LOVE Native palette lifecycle in a
  PTY against a stub SDK: startup detection, `love-check`, `love-build`,
  `love-package` exit 0, `love-native.json` and registry artifacts.
- The PTY end-to-end flow (`tests/studio_e2e.py`) covers project open,
  explorer navigation, multi-cursor editing plus undo, global search,
  completion, targets, dependency graph, a real broken build with
  diagnostics, the fix and rebuild, editing during an external run, running,
  cancelling, Git status and a diff hunk. Definition navigation and the
  symbols outline are exercised manually, not by that script yet (the symbol
  flattening has unit tests in `tests/test_studio.lua`).
