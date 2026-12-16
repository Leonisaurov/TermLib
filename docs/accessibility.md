# Accessibility

A checkable matrix, not a promise. `tests/test_accessibility.lua` is the
executable part; the rows below say exactly what is covered where.

## What the automated matrix checks

For DB Explorer and Log Viewer, on a headless terminal, with the real widget
trees:

| Check | How |
| --- | --- |
| Keyboard-only navigation | every control is reached with `Tab`/`Shift-Tab` dispatched as real key events; no mouse |
| Focus order | one full Tab cycle visits every focusable widget exactly once and returns to the start; `Shift-Tab` goes back |
| Visible focus | focusing a widget adds an SGR with a non-color attribute (bold, underline or reverse) that is absent otherwise |
| Not color-only | selection (`▸`), bookmarks (`★`), modes (`RO`) and NULL/BLOB values are words or markers |
| Keyboard-only task | Log Viewer: `Ctrl-F`, typed text and `Enter` filter the view; `Ctrl-S` reaches the search |
| High contrast | `tui.theme.high_contrast()` covers every role and gives focus/selection states underline or reverse video |
| Tiny terminals | drawing at 40x12, 30x8 and 20x5 does not fail |
| Plain text | the rendered screen is inspected as plain text, without relying on colors |

## Per application

| Application | State | Evidence |
| --- | --- | --- |
| DB Explorer | PASS (headless matrix) | `test_accessibility` |
| Log Viewer | PASS (headless matrix) | `test_accessibility` |
| Studio | PARTIAL | `tests/studio_e2e.py` drives a real PTY by keyboard (open, global search, quit); the focus-order matrix is not asserted programmatically |
| Notes | NOT COVERED | `apps/notes/main.lua` builds and runs its app in one script; no automated keyboard test exists yet |

## Terminals and protocols

- `termlib.caps`, the Kitty keyboard protocol, focus events, OSC 8 and OSC 52
  (off by default) are preserved; tmux 3.8 was tested for real.
- kitty and foot are installed but cannot run without a display: untested, not
  claimed.
- Screen-reader compatibility is **not** validated: the renderer speaks
  terminal cells and escapes, and no assistive technology was tested.

## Honest gaps

- Studio focus order and Notes keyboard navigation are not asserted.
- No test checks a real terminal emulator's accessibility tree.
- High contrast is a theme with non-color cues; actual contrast ratios on a
  given palette are not measured.
