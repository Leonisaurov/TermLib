# Tutorial: your first TermLib application

This is the short path from an empty directory to a running terminal UI.
The component catalogue is in [api.md](api.md); the extension registry is in
[extensions.md](extensions.md).

## 1. Install TermLib

From a source checkout (nothing is published to a remote rock repository):

```sh
luarocks --tree ./rocks --lua-version 5.4 make termlib-0.4.0-1.rockspec
LUA_PATH="./rocks/share/lua/5.4/?.lua;./rocks/share/lua/5.4/?/init.lua;;" lua5.4
```

Or use the source tree directly by adding `src/` to `package.path`:

```lua
package.path = "/path/to/TermLib/src/?.lua;/path/to/TermLib/src/?/init.lua;" .. package.path
```

TermLib needs no C module and no build step.

## 2. A first window

```lua
local tui = require("termlib")

local app = tui.app({ mouse = true })
local box = tui.box{ border = "rounded", title = "Hello", padding = 1, gap = 1 }

box:add(tui.label("A tiny terminal UI in pure Lua."))
box:add(tui.button{ text = "Quit", on_click = function() app:quit() end })

app:set_root(box)
app:run()
```

Run it with `lua hello.lua`. Tab moves focus, Enter activates the focused
button, Ctrl-C restores the terminal and quits.

## 3. Reactivity

State is a signal; widgets can bind to it and re-render only the changed
region:

```lua
local state = tui.reactive.store({ count = 0 })
local label = tui.label(function() return "count: " .. state.count end)
box:add(label)
box:add(tui.button{ text = "+1", on_click = function() state.count = state.count + 1 end })
```

`docs/api.md` lists the reactive primitives, layout constraints, layers,
input bindings and every widget.

## 4. Test without a terminal

The app runs headless in tests, so UI logic is testable without a PTY:

```lua
local app = tui.app({ headless = true, width = 80, height = 24 })
app:set_root(box)
app:step(0)                 -- one frame
app:key("tab")              -- synthetic input
app:key("enter")
local screen = app:screen()  -- the cell buffer
```

`tests/test_app.lua` uses exactly this API.

## 5. Extend it

An extension is an ordinary Lua module that returns a descriptor:

```lua
-- acme/gauge.lua
return {
  name = "acme.gauge",
  version = "1.0.0",
  kind = "widget",
  requires = { "termlib>=0.4" },
  value = function(opts) ... end,
}
```

Load it with the per-application registry:

```lua
local registry = tui.plugin.registry()
registry:load("acme.gauge")
local gauge = registry:get("acme.gauge").value{ value = 42 }
```

The working examples live in `examples/extensions/termlib-plugin/`; the full
lifecycle (dependencies, teardown, dispose) is documented in
[extensions.md](extensions.md).

## 6. Build and package with luamake

The repository builds itself:

```sh
lua bin/luamake build          # library bundle, tests, apps
lua bin/luamake test           # the full suite
lua bin/luamake install ~/.local
lua bin/luamake package        # build/termlib-0.4.0.tar.gz
```

`bin/luamake` is a launcher: it finds a Lua interpreter (`LUA` wins, then
`lua`, `lua5.5` ... `luajit`). See [luamake.md](luamake.md) for the DSL and
[distribution.md](distribution.md) for the install layout.

## Where to go next

- [api.md](api.md): every public component and function.
- [extensions.md](extensions.md): plugins for TermLib and luamake.
- [stability.md](stability.md): what is stable, experimental or internal.
- [studio.md](studio.md): the IDE built on the framework.
- `examples/`: dashboard, todo, file manager and more.
