# TermLib API reference

Load the library with `local tui = require("termlib")` (put `src/?.lua` and
`src/?/init.lua` on `package.path`, or use `build/lib/termlib.lua`).

Classes live in `tui.widgets.<Name>` (e.g. `tui.widgets.Input`); lowercase
constructors such as `tui.input(opts)` are shortcuts for `<Class>.new(opts)`.

## Stability policy

| Level | What | Promise |
| --- | --- | --- |
| stable | `tui.app`/`App`, widget constructors and their documented methods, `widget`, `screen`, `terminal`, `style`, `theme`, `unicode`, `utf8`, `wcwidth`, `keys`, `event`, `reactive`, `document` backends (`lines`, `gapbuffer`, `piecetable`, `indexed` core), `size`, `util` | no breaking change without a major version and a deprecation warning |
| experimental | `commands`, `inspect`, `plugin`, `document.indexed()` extras (`checkpoint`, `restore`, `slice`, `set_undo_limit`, `transaction`, `stats`, `measure`, `defrag`, `compact_segments`, `compact`), luamake extensions (`add_generator`, rules with `on_plan_file`), C++ modules subset, plugin/extension shapes | may change in a minor release; changes are listed in the handoff/docs |
| internal | names starting with `_`, `*.internal` fields, widget storage details, the script sandbox environment | no promise |

Versioning is semantic (`MAJOR.MINOR.PATCH`, currently 0.x): a 0.x minor may
break experimental APIs, stable APIs only with a documented deprecation
cycle. Widgets are disposable objects: `widget:detach()` releases reactive
effects, and an application owns its trees and layers.

## Application

### `tui.app(opts)` / `tui.App.new(opts)`

| Option | Default | Meaning |
| --- | --- | --- |
| `terminal` | auto | terminal backend (see below) |
| `theme` | default theme | role → style overrides |
| `quit_on_ctrl_c` | `true` | Ctrl-C stops the app even when a widget is focused |
| `mouse` | `false` | enable SGR mouse tracking on the real terminal |
| `on_quit` | – | called after the terminal is restored |
| `on_key` | – | global key handler for unconsumed events |
| `on_resize` | – | called with `(width, height)` after a resize |

Methods:

| Method | Description |
| --- | --- |
| `app:set_root(widget)` | set (and attach) the root widget |
| `app:run()` | run until `quit`/EOF, restoring the terminal afterwards |
| `app:quit()` | stop the loop |
| `app:invalidate()` | request a full repaint |
| `app:invalidate_rect(x, y, w, h)` | mark a region dirty |
| `app:invalidate_widget(w)` | mark a widget's bounds dirty |
| `app:relayout()` | recompute size, buffers and layout |
| `app:set_theme(overrides)` | merge a theme and repaint |
| `app:push_layer(widget, opts)` | add a layer; `opts.modal` (true), `opts.focus` (true) |
| `app:pop_layer(widget?)` | remove a layer (topmost match) |
| `app:close_all_layers()` | |
| `app:top_layer()` | |
| `app:capture_mouse(widget)` / `app:release_mouse()` | route mouse events until release |
| `app:focus_next(dir)` | move the focus ring |
| `app:focus_widget(w)` | focus a specific widget |
| `app:get_focused()` | current focused widget |
| `app:after(ms, fn)` | one-shot timer → id |
| `app:every(ms, fn)` | repeating timer → id |
| `app:cancel(id)` | cancel a timer |
| `app:draw()` | force one frame (used by tests) |

### Events

```lua
{ type = "key", key = "a", text = "a", ctrl = false, alt = false, shift = false }
{ type = "key", key = "up" }
{ type = "mouse", x = 10, y = 4, button = "left", action = "press",
  shift = false, alt = false, ctrl = false }
{ type = "paste", text = "multi\nline" }
```

Key names: printable characters (`"a"`, `"日"`, `"space"`), `enter`, `tab`,
`backtab`, `backspace`, `escape`, `delete`, `insert`, `home`, `end`, `pageup`,
`pagedown`, `up`, `down`, `left`, `right`, `f1`…`f12`.

Mouse buttons: `left`, `middle`, `right`, `wheel_up`, `wheel_down`, `none`.
Actions: `press`, `release`, `drag`, `move`.

### Commands and keybindings (`tui.commands`, experimental)

```lua
local commands = tui.commands.new()
commands:register("save", { description = "Save", keys = { "ctrl+s" },
  run = function() save() end })
app:set_commands(commands) -- bound chords run before the focused widget
```

| Method | Description |
| --- | --- |
| `commands:register(name, spec)` | `spec = {description, run, keys, group, enabled}` |
| `commands:bind(key, name)` / `unbind(key, name?)` | add/remove a chord binding |
| `commands:handle(event)` | run the first enabled command bound to the chord |
| `commands:run(name, ...)` | run by name |
| `commands:list(filter)` / `palette(query)` | sorted commands; palette filters by substring |
| `commands:key_of(name)` / `bindings()` | introspection |
| `tui.commands.chord(event)` | canonical chord string ("ctrl+shift+p") |

Instances are independent: several applications in one process do not share
shortcuts.

### Development tools (`tui.inspect`, experimental)

| Function | Description |
| --- | --- |
| `inspect.walk(root, fn)` | depth-first widget traversal |
| `inspect.tree(root, opts)` | readable tree; `opts.bounds`, `opts.focus`, `opts.max_depth` |
| `inspect.stats(root)` | widget/focusable/visible counts, per-class totals, depth |
| `inspect.regions(app)` | full-repaint flag and dirty region count |
| `inspect.enable_perf(app)` / `inspect.perf(app)` | per-frame draw timing (last/average/max) |
| `inspect.leaks(app)` | still-mounted widgets, registered effects, layers |

Everything is opt-in: normal rendering does no inspection work.

### Extension registry (`tui.plugin`, experimental)

```lua
local registry = tui.plugin.new{ ctx = { app = app } }
registry:register_module("acme.gauge")   -- an installed module returning a descriptor
registry:load("acme.theme")              -- loads its requirements first
registry:get("acme.gauge").value         -- what the extension provides
registry:dispose()                      -- teardown in reverse load order
```

A descriptor is `{ name, version = "MAJOR.MINOR.PATCH", kind, requires, setup,
teardown, value }`, where `kind` is one of `widget`, `theme`, `command`,
`service`, `plugin` or `adapter`. Requirements are `"name"` or
`"name>=1.0"` (`>`, `<`, `<=`, `=`, `~`, `^` are supported); a requirement on
`termlib` is checked against the running version. `setup(ctx)` may return a
handle passed to `teardown(ctx, handle)`.

| Method | Description |
| --- | --- |
| `plugin.new(opts)` | independent registry; `opts.ctx` is shared with setups, `opts.version`/`opts.product` override the product entry |
| `register(descriptor)` / `register_module(module, overrides?)` | add an extension |
| `resolve(name)` | dependency-ordered descriptors (raises on missing, mismatch or cycle) |
| `load(name)` / `load_all()` | run setups once |
| `unload(name)` | teardown; refused while a loaded extension depends on it |
| `dispose()` | unload everything in reverse order |
| `get(name)` / `list(kind?)` / `is_loaded(name)` / `loaded_names()` | introspection |

Registries are per instance: several applications in one process never share
extensions. The registry is a lifecycle and dependency mechanism, not a
sandbox: an extension is trusted Lua installed on `package.path`.

## Widget base

`tui.widget` is the base class. Every widget accepts these options:
`visible`, `enabled`, `focusable`, `flex`, `align`, `id`, `style`, `width`,
`height`, `min_width`, `max_width`, `min_height`, `max_height`, `grid_row`,
`grid_col`.

| Method | Description |
| --- | --- |
| `w:add(child)` | add a child widget |
| `w:remove(child)`, `w:clear()` | |
| `w:layout(rect)` | assign bounds and lay out children |
| `w:draw(screen)` | draw into a screen |
| `w:handle(event)` | handle an event (bubbles to parents) |
| `w:on_capture(event)` | capture-phase hook (override) |
| `w:on_key(event)`, `w:on_mouse(event)`, `w:on_paste(event)` | overridable hooks |
| `w:preferred_size(max_w, max_h)` | desired size |
| `w:invalidate()` | mark the widget's region dirty |
| `w:translate(dx, dy)` | move the subtree without relayout |
| `w:find_at(x, y)` | deepest widget under a screen position |
| `w:collect_focusables(list)` | |
| `w:contains(x, y)` | |
| `w:effect(fn)`, `w:bind(source, apply)` | reactive integration (see below) |
| `w:on_mount()`, `w:on_unmount()` | lifecycle hooks |
| `w:attach(app)`, `w:detach()` | manual lifecycle |

Subclassing:

```lua
local Widget = require("termlib.widget")
local MyWidget = Widget.extend()      -- or Widget.extend(OtherClass)
MyWidget.__name = "MyWidget"
function MyWidget:init(opts)
  Widget.init(self, opts)            -- call the base explicitly
  self.value = opts.value
end
function MyWidget:draw(screen)
  screen:print(self.x, self.y, tostring(self.value), self:style_of("label"))
end
function MyWidget:on_key(event)
  if event.key == "enter" then return true end
  return false
end
```

`self.super` exists but resolves dynamically on the instance; call the base
class function explicitly (`Widget.init(self, ...)`) for anything deeper than
one level.

## Containers and layout

### `tui.box(opts)`

| Option | Default | Meaning |
| --- | --- | --- |
| `border` | `"none"` | `none`, `single`, `rounded`, `double`, `heavy`, `ascii` |
| `title`, `title_align` | –, `"left"` | title on the top border (`left`/`center`/`right`) |
| `padding` | `0` | number or `{ l, r, t, b }` / `{ x, y }` |
| `direction` | `"column"` | `"column"` or `"row"` |
| `gap` | `0` | space between children |
| `background` | – | fill style (an empty string fills with the default style) |
| `border_style`, `title_style` | theme | |

Layout rules: fixed children get their preferred size (or their `width`/
`height` spec), children with `flex > 0` share the leftover space, cross-axis
children stretch unless `align` is set. Dimensions accept numbers, `"50%"`,
`{ percent = 50 }` or `"auto"`; `min_*`/`max_*` clamp them.

### `tui.grid(opts)`

`columns` is a number or a list of track specs (`8`, `"1fr"`, `"50%"`,
`"auto"`); `rows` is optional; `gap`/`column_gap`/`row_gap` add spacing.
Children flow in reading order or use `grid_row`/`grid_col`.

### `tui.splitpane(opts)`

Two panes with a divider: `direction` (`"row"`/`"column"`), `ratio` (0.5),
`min_size` (3), `resizable` (true), `children = { first, second }`. Drag the
divider with the mouse or use the arrows while focused.

### `tui.scrollview(opts)`

A viewport over one content widget (`content` or the first `add`): arrow/page/
home/end keys, mouse wheel, optional `scrollbar`, automatic scrolling to keep
the focused child visible. `scrollview:scroll_to(offset)`, `:max_offset()`,
`:viewport()`.

## Widgets

| Constructor | Class | Keys / notes |
| --- | --- | --- |
| `tui.label(opts)` | Label | `text`, `text_align`/`align`, `valign`, `wrap` |
| `tui.button(opts)` | Button | Enter/Space/left click → `on_click(button)` |
| `tui.input(opts)` | Input | `value`, `placeholder`, `mask`, `max_length`, `min_width`, `on_change`, `on_submit`; arrows, Home/End, Ctrl-A/E/U/K/W; `set_value(v)` |
| `tui.textarea(opts)` | Textarea | `value`, `readonly`, `on_change`; `text()`, `set_value(v)` |
| `tui.list(opts)` | List | `items`, `selected`, `marker`, `empty_text`, `on_select`, `on_change`, `on_key(event, list)`; `set_items`, `select(i)` |
| `tui.menu(opts)` | Menu | `items` (`{ label, key, action }`), `selected`, `on_select`; hotkeys activate items |
| `tui.table(opts)` | Table | `columns`, `rows`, `header`, `accessor`, `on_select`, `on_change`; `set_rows` |
| `tui.progress(opts)` | Progress | `value` 0..1, `label`, `show_percent`, `complete`, `empty`; `set(v)` |
| `tui.checkbox(opts)` | Checkbox | `label`, `checked`, `on_toggle`; Space/Enter toggles |
| `tui.spinner(opts)` | Spinner | `frames`, `interval`; animates while attached |
| `tui.radio(opts)` | Radio | `items`, `selected`, `on_change`; `value()` |
| `tui.slider(opts)` | Slider | `min`, `max`, `step`, `value`, `on_change`; arrows/Home/End, mouse drag |
| `tui.select(opts)` | Select | `options`, `selected`, `placeholder`, `on_change`; Enter opens a popup |
| `tui.tabs(opts)` | Tabs | `tabs = { { title, content } }`, `active`; Left/Right switch; `set_active`, `remove_tab` |
| `tui.treeview(opts)` | TreeView | `nodes` (`{ text, children, expanded }`), `on_select`, `on_change`; Right/Left expand/collapse |
| `tui.markdown(opts)` | Markdown | `text`; headings, lists, quotes, code fences, inline styles; scrolls |
| `tui.editor(opts)` | Editor | `text`, `readonly`, `show_numbers`, `wrap`, `tab_width`, `tab_inserts`, `highlight(line, line_no)`, `on_change`, `max_undo`, `max_undo_bytes`, `auto_compact`, `compact_every`, `defrag_window`, `max_segment_bytes`; selection, undo/redo, `goto_line`, `select_range`, `text()`, `set_text`, `document()`, `compact(opts)`, folding (`fold`, `unfold`, `toggle_fold`, `fold_containing`, `folded_lines`, `clear_folds`), bookmarks (`toggle_bookmark`, `bookmark_lines`, `goto_bookmark`, `clear_bookmarks`); Ctrl+click adds a cursor and all cursors edit together |
| `tui.fileexplorer(opts)` | FileExplorer | `path`, `show_hidden`, `on_open(path, entry)`, `on_change_dir(path)`; Enter opens, Backspace goes up |
| `tui.commandpalette(opts)` | CommandPalette | `commands` (a `tui.commands` registry), `query`, `placeholder`, `on_run(command)`, `on_close()`; typing filters, arrows move, Enter runs, Escape closes |
| `tui.sparkline(opts)` | Sparkline | `values`, `min`, `max`, `chars`; `set_values`, `push(v)` |
| `tui.popup(opts)` | Popup | `child`, `x`, `y`, `w`, `h`, `transparent`; `close()` pops its layer |
| `tui.dialog(opts)` | Dialog | `title`, `message`, `content`, `buttons`, `width`, `height`; `open(app)`, `close()` |
| `tui.tooltip` | module | `show(app, text, x, y, { timeout })`, `hide(app)` |

Editor keys: arrows (Shift extends the selection), Home/End, PageUp/PageDown,
Enter, Backspace/Delete, Ctrl-A (select all), Ctrl-Z/Ctrl-Y (undo/redo),
Ctrl-Left/Right (word movement), Ctrl-Home/End (document bounds). Tab bubbles
to the app unless `tab_inserts = true`. Ctrl+click places an extra cursor;
movement, insertion, backspace and deletion apply to every cursor, and one
undo step covers the whole multi-cursor edit. With `wrap = true` long lines
are laid out over several screen rows.

## Documents

Byte-offset text storage backends behind one interface (`tui.document`):

| Constructor | Structure |
| --- | --- |
| `tui.document.lines(text)` | array of lines |
| `tui.document.gapbuffer(text)` | gap buffer |
| `tui.document.piecetable(text)` | piece table |
| `tui.document.indexed(text)` | piece table in a balanced tree with a line index |

Common interface (byte offsets are 0-based): `text()`, `len()`,
`line_count()`, `line(i)`, `insert(offset, s)`, `delete(offset, n)`,
`find(needle, init)`, `memory()`.

`indexed` additionally provides `line_offset(i)`, `line_of_offset(o)`,
`line_col(o)`, `offset(line, col)`, `replace(offset, n, s)`,
`begin_group()`/`end_group()`, `undo()`/`redo()`, `can_undo()`,
`can_redo()`, `version()`, `checkpoint()`/`restore(root)`, `stats()`,
`measure()`, `defrag(opts)`, `compact_segments(opts)` and `compact(opts)`.
Its nodes are persistent: undo/redo swaps a tree root and shares untouched
nodes instead of copying the document.

`checkpoint()` returns an opaque root that stays valid while the caller holds
it (roots are registered weakly); `compact_segments()` only rewrites pieces
reachable from roots that are still alive, so snapshots survive compaction
with identical content. `defrag()` coalesces one window of the current tree
per call and `compact_segments()` reclaims dead bytes of live segments;
`opts.window_bytes` and `opts.max_segment_bytes` bound the work per call, so
both can run from an idle handler. `stats()` reports the current tree counts
and `measure()` splits estimated bytes between the current tree and history
(an estimate, documented as such).

Editor history is bounded twice: `max_undo` entries (200 by default) and
`max_undo_bytes` (8 MB by default). When the byte budget is exceeded, the
oldest half of the undo history is discarded first, then the oldest redo
entries; the current text is never discarded. `auto_compact` (on by default)
runs one `compact()` unit every `compact_every` snapshots.

## Styling

```lua
tui.style.parse("bold red")
tui.style.parse("bold fg:#ff8800 bg:blue")
tui.style.new{ fg = "green", bold = true }
tui.style.sgr(style_or_spec_or_raw_sgr)
```

Named 16 colors, `bright_*`, integers 0-255, `"#rrggbb"` and `{ r, g, b }` are
accepted. The theme (`termlib.theme`) maps roles (`border`, `title`, `button`,
`button_focused`, `input`, `list_selected`, `table_header`, `progress`, `tab`,
`editor_selection`, …) to styles; `app{ theme = { role = "bold blue" } }`
overrides them.

## Reactive values

```lua
local r = tui.reactive
local count = r.signal(0)
local double = r.computed(function() return count.get() * 2 end)
local dispose = r.effect(function() print(double.get()) end)
count.set(1)          -- effect runs once (batched internally)
r.batch(function() count.set(2); count.set(3) end) -- effect runs once
dispose()

local store = r.store{ name = "a" }
store.get("name"); store.set("name", "b"); store.signal("name"); store.keys()
```

`widget:bind(signal, function(value, widget) ... end)` creates an effect owned
by the widget; effects are disposed on `detach()`.

## Screen (low level)

`tui.screen.new(w, h)` → object with `w`, `h`, `cells`, `cursor`.

| Method | Description |
| --- | --- |
| `print(x, y, text, style)` | write text (clusters, wide chars, `\n`, `\t`) |
| `set(x, y, ch, style, width)` | one cell |
| `get(x, y)` | cell `{ ch, s, w, cont }` |
| `fill(x, y, w, h, ch, style)`, `hline`, `vline` | |
| `box(x, y, w, h, { border, title, title_align, style, title_style })` | |
| `clear(style)`, `resize(w, h)` | |
| `push_clip(x, y, w, h)`, `pop_clip()`, `clip_rect()` | hierarchical clipping |
| `set_cursor(x, y, visible)`, `set_width_policy(policy)` | |
| `to_string({ trim })` | plain text snapshot |
| `render(prev, regions)` | minimal escape sequence diff |

## Terminal backends

`tui.terminal.new(opts)`:

| Option | Meaning |
| --- | --- |
| `backend` | `"auto"` (default), `"posix"`, `"dumb"`, `"headless"`, or a custom table |
| `input`, `output` | streams (default stdin/stdout) |
| `width`, `height`, `size` | fixed size or `size()` function |
| `script` | headless input tokens (implies the headless backend) |

Methods: `size()`, `raw(on)`, `write(s)`, `flush()`, `read(n)`, `alt_screen(on)`,
`write_plain(text)`, `close()`. Fields: `plain` (no ANSI output), `timed`
(a nil read means timeout, not EOF), `backend`.

In the **dumb** backend each input line is a key token (`up`, `ctrl+c`,
`text:literal`, or literal text typed character by character) and the final
frame is printed as plain text. In the **headless** backend `script` entries are
consumed in order and the script ending is EOF; captured frames are available
in `terminal.plain_frames` and `app.last_plain`.

## Input parser

`tui.keys.Parser.new()` → `parser:feed(bytes)` returns events,
`parser:flush()` resolves a pending escape, `parser:pending()` reports buffered
bytes. `tui.keys.encode(token)` turns `"up"`, `"ctrl+c"`, `"alt+x"`,
`"text:up"` or literal text into terminal bytes.

## Text primitives

- `tui.unicode` – clusters, width policy, truncate/fit/slice (see
  [unicode.md](unicode.md)).
- `tui.utf8` – `decode`, `encode`, `chars`, `len`, `sub`, `truncate`.
- `tui.wcwidth` – `charwidth`, `strwidth`, `truncate`, `fit`, `slice`.
- `tui.ansi` – escape sequence builders (including kitty keyboard, focus
  events, OSC 8 hyperlinks and OSC 52 clipboard).
- `tui.caps.detect(env, overrides)` – terminal capability matrix and protocol
  policy (`osc52` is `"deny"` by default); `tui.caps.summary(caps)`.
- `tui.app().copy(text)` – OSC 52 write, refused unless the policy allows it.
- `tui.event.timers()` – the timer wheel (`after`, `every`, `cancel`,
  `advance(ms)`, `run()`, `next_delay(cap)`).
- `tui.util` – `shell_quote`, `exec_capture`, `join`, `dirname`, `basename`,
  `exists`.
