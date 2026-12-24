# TermLib

A terminal UI framework and a build tool, both written **entirely in Lua** -
no C modules, no FFI, no embedded runtime.

- **TermLib** (`src/termlib`): widget-based TUI framework with a diff
  renderer, region invalidation, layers, focus/event capture, flexbox/grid
  layout, Unicode 15.1.0 grapheme segmentation (official UAX #29 conformance
  test passing), reactive state, a rich widget set (editor, tree view, tabs,
  tables, dialogs, markdown, …) and POSIX, plain-text and headless terminal
  backends.
- **luamake** (`luamake/`, `bin/luamake`): a build tool written entirely in
  Lua that executes `xmake.lua`-style project files - real xmake is C + Lua, so
  this project ships a pure-Lua one. It builds Lua projects and native C/C++
  projects (gcc/clang, depfiles, static/shared libraries, executables) with
  per-file incremental builds and a dynamic parallel ready-queue scheduler
  over real OS processes, content-hash caching, custom rules/hooks/options/
  modes/toolchains and a semver package manager with lockfiles and SHA-256
  integrity.
- **TermLib Studio** (`studio/`): a demo IDE (explorer, tabs, editor, search,
  command palette, diagnostics, themes, non-blocking builds) built only on
  TermLib's public API and luamake.
- **More demos** (`examples/`): hello, demo, todo, a dual-pane file manager
  and a metrics dashboard.

Runs on Lua 5.1 (LuaJIT) through Lua 5.5. Verified on PUC Lua 5.1, 5.2, 5.3,
5.4, 5.5 and LuaJIT (the full suite on each; the current count and the
per-commit matrix live in [matrix.md](docs/matrix.md)), plus real pty
scenarios and a differential corpus against real Xmake 3.1.3. See
[compatibility.md](docs/compatibility.md).

## Quick start

Put `src/?.lua` and `src/?/init.lua` on `package.path` (or use the bundle
`build/lib/termlib.lua`):

```lua
local tui = require("termlib")

local app = tui.app({ mouse = true })
local box = tui.box{ border = "rounded", title = "TermLib", padding = 1, gap = 1 }
box:add(tui.label("Hello from a pure-Lua TUI"))
box:add(tui.button{ text = "Quit", on_click = function() app:quit() end })

app:set_root(box)
app:run()
```

Reactive state and layers:

```lua
local count = tui.reactive.signal(0)
local label = tui.label("0")
label:bind(count, function(value, widget) widget.text = "clicks: " .. value end)

app:push_layer(tui.dialog{
  title = "Confirm",
  message = "Delete the file?",
  buttons = { { text = "Delete", on_click = do_it }, { text = "Cancel" } },
})
```

## Build and test

```sh
lua bin/luamake init myapp     # new conventional Lua project
lua bin/luamake inspect        # targets and default run target (--json)
lua bin/luamake build          # bundle + test target + Studio
lua bin/luamake build hello    # one target
lua bin/luamake run hello
lua bin/luamake -j 4 build
lua bin/luamake --mode=debug build
lua bin/luamake test
lua bin/luamake pkg list
lua bin/luamake package

lua tests/run.lua              # direct
lua5.4 tests/run.lua
luajit tests/run.lua
python3 tests/pty_test.py      # real pty: keyboard, mouse, resize
```

Examples: `examples/hello.lua`, `examples/demo.lua`, `examples/todo.lua`.
Run them through the build (`lua build/bin/demo`) or directly
(`lua examples/demo.lua`). Without a terminal they fall back to plain text
(`printf 'tab\nenter\n' | lua build/bin/hello`).

## Widgets

`box, label, button, input, textarea, list, menu, table, progress, checkbox,
spinner, grid, scrollview, splitpane, popup, tabs, treeview, radio, slider,
sparkline, select, dialog, markdown, editor, fileexplorer` plus
`tooltip.show/hide`.

Constructors are lowercase (`tui.editor{...}`); classes live in
`tui.widgets.<Name>`.

## Documentation

| Document | Contents |
| --- | --- |
| [architecture](docs/architecture.md) | module graph, rendering pipeline, invalidation, focus/layers, reactivity, timers, build engine |
| [API reference](docs/api.md) | every module, widget, option, method and event |
| [Unicode](docs/unicode.md) | grapheme segmentation and width policies |
| [luamake](docs/luamake.md) | build tool reference: DSL, kinds, native builds, packages, security |
| [Xmake compatibility](docs/xmake-compatibility.md) | feature-by-feature matrix |
| [Xmake reference + corpus](docs/xmake-reference.md) | how Xmake was obtained, corpus scenarios and results |
| [Compatibility](docs/compatibility.md) | Lua interpreters and platforms |
| [Distribution](docs/distribution.md) | install/uninstall/package, CLI manual, LuaRocks, name conflict |
| [Tutorial](docs/tutorial.md) | first TermLib application, reactivity, headless tests, extensions |
| [Quick start](docs/quickstart.md) | five-minute install, `init`, build/run/test, package/relocate, Studio, inspect JSON |
| [Getting started](docs/getting-started.md) | install (conventional and native), a Lua project, machine code, packages, Studio, the LuaNC backend, strict AOT vs dynamic, migrating from Xmake |
| [LuaNC integration](docs/luanc.md) | optional native compiler contract and the audit of runtime dependencies |
| [Stability and security](docs/stability.md) | API stability levels, versioning, trust model |
| [Changelog](CHANGELOG.md) | per-generation changes |
| [Pending](docs/pending.md) | precise list of unfinished or unverified work |
| [Dependencies](docs/dependencies.md) | external system tools and why |
| [Benchmarks](docs/benchmarks.md) | before/after numbers, memory, chart |
| [Product budgets](docs/PRODUCT_BUDGETS.md) | explicit startup/idle/memory/render/build/distribution budgets and checker |
| [Security boundaries](docs/SECURITY_BOUNDARIES.md) | product trust boundaries, hardening and security-review handoff (not a certification) |
| [Q13 validation request](docs/Q13_PRODUCT_VALIDATION_REQUEST.md) | focused independent product stabilization validation request (Quality Lab) |
| [Release readiness](docs/RELEASE_READINESS.md) | explicit conventional release gates, separate experimental LuaNC/LÖVE Android criteria and current status |
| [Integration ledger](docs/INTEGRATION_LEDGER.md) | current component commitments, CI evidence, security findings, acceptance verdicts and blockers (plus historical Q9/Q11/Q12 evidence) |
| [Integration handoff](docs/HANDOFF_INTEGRATION.md) | resumable Product Engineering integration summary, pending external handoffs and reproduction commands |
| [Product provenance](PRODUCT_PROVENANCE.md) | exact integrated candidate archive hashes/sizes/counts, CI run provenance and validation evidence (not shipped in archives) |
| [Testing](docs/testing.md) | suites, results and gaps |
| [Studio](docs/studio.md) | the demo IDE, keys and captures |

## Layout

```
src/termlib/     library modules + widgets/
shared/          process/job engine shared by luamake and Studio
luamake/         build tool
bin/luamake      launcher
studio/          TermLib Studio
examples/        hello, demo, todo, filemanager, dashboard
tests/           Lua suite + pty test
benchmarks/      benchmark and chart generators
tools/           capture and Unicode table generation
data/ucd/        pinned Unicode 15.1.0 data files
docs/            documentation, captures, GIF/PNG/SVG
xmake.lua        project definition executed by luamake
checkpoints/     recoverable generation baselines
```

## Limitations

- Interactive TermLib targets POSIX terminals; other platforms get plain-text
  output unless a custom backend is provided.
- Unicode property tables are a compact approximation (see the Unicode doc).
- Timers are cooperative (100 ms granularity, no signal handlers in pure Lua).
- Remote package repos need `curl`; native builds need a C toolchain.
- Windows is not supported by luamake (POSIX shell utilities assumed).
