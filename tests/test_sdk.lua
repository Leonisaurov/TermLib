-- SDK surface: commands/keybindings and development inspection tools.
local t = require("harness")
local tui = require("termlib")

t.describe("commands", function()
  t.it("registers, binds and dispatches a chord", function()
    local commands = tui.commands.new()
    local ran = 0
    commands:register("save", { description = "Save", keys = { "ctrl+s" },
      run = function() ran = ran + 1 end })
    local handled = commands:handle({ type = "key", key = "s", ctrl = true })
    t.ok(handled)
    t.eq(ran, 1)
    t.not_ok(commands:handle({ type = "key", key = "x" }))
  end)

  t.it("respects shift and alt in the chord", function()
    local commands = tui.commands.new()
    local which
    commands:register("a", { keys = { "ctrl+p" }, run = function() which = "a" end })
    commands:register("b", { keys = { "ctrl+shift+p" }, run = function() which = "b" end })
    commands:handle({ type = "key", key = "p", ctrl = true, shift = true })
    t.eq(which, "b")
    commands:handle({ type = "key", key = "p", ctrl = true })
    t.eq(which, "a")
  end)

  t.it("keeps independent registries per instance", function()
    local first, second = tui.commands.new(), tui.commands.new()
    first:register("only-first", { run = function() return 1 end })
    t.ok(first:exists("only-first"))
    t.not_ok(second:exists("only-first"))
  end)

  t.it("skips disabled commands and filters the palette", function()
    local commands = tui.commands.new()
    commands:register("open.file", { description = "Open a file" })
    commands:register("open.recent", { description = "Recent files" })
    commands:register("save", { description = "Save", enabled = false })
    local matches = commands:palette("open")
    t.eq(#matches, 2)
    t.eq(matches[1].name, "open.file")
    t.eq(#commands:palette(""), 2) -- the disabled command is not offered
    t.not_ok(commands:handle({ type = "key", key = "s", ctrl = true }))
  end)
end)

t.describe("inspect", function()
  local function sample()
    local box = tui.box{ border = "single" }
    box:add(tui.label("one"))
    local inner = box:add(tui.box{})
    inner:add(tui.button("two"))
    return box
  end

  t.it("walks the widget tree and counts classes", function()
    local root = sample()
    local stats = tui.inspect.stats(root)
    t.eq(stats.widgets, 4)
    t.eq(stats.by_class.Box, 2)
    t.eq(stats.by_class.Button, 1)
    local tree = tui.inspect.tree(root)
    t.contains(tree, "Box")
    t.contains(tree, "Button")
    t.contains(tree, "\n  ")
  end)

  t.it("reports regions and optional frame timings", function()
    local app = tui.app{ terminal = tui.terminal.new{ backend = "headless", script = {},
      width = 20, height = 6 } }
    app:set_root(sample())
    app:run()
    local regions = tui.inspect.regions(app)
    t.eq(type(regions.regions), "number")
    tui.inspect.enable_perf(app, true)
    app:draw()
    local perf = tui.inspect.perf(app)
    t.eq(perf.frames, 1)
    t.ok(perf.average >= 0)
    t.ok(perf.max >= perf.average)
  end)

  t.it("detects widgets and effects left mounted after detach", function()
    local app = tui.app{ terminal = tui.terminal.new{ backend = "headless", script = {},
      width = 20, height = 6 } }
    local root = sample()
    app:set_root(root)
    t.ok(tui.inspect.leaks(app).mounted > 0)
    root:detach()
    local leaks = tui.inspect.leaks(app)
    t.eq(leaks.mounted, 0)
    t.eq(leaks.effects, 0)
  end)
end)

t.describe("app commands", function()
  t.it("runs a bound command before the focused widget", function()
    local terminal = tui.terminal.new{ backend = "headless", width = 30, height = 5,
      script = { "ctrl+x" } }
    local app = tui.app{ terminal = terminal }
    local commands = tui.commands.new()
    local ran, widget_saw = false, false
    commands:register("global", { keys = { "ctrl+x" }, run = function() ran = true end })
    local input = tui.input{}
    input.on_key = function() widget_saw = true end
    local root = tui.box{}
    root:add(input)
    app:set_root(root)
    app:set_commands(commands)
    app:run()
    t.ok(ran, "command ran")
    t.not_ok(widget_saw, "widget did not receive the intercepted chord")
  end)
end)

t.describe("command palette widget", function()
  local function palette(setup)
    local commands = tui.commands.new()
    commands:register("open.file", { description = "Open a file", group = "file",
      run = function() setup.ran = "open" end })
    commands:register("open.recent", { description = "Open recent", group = "file",
      run = function() setup.ran = "recent" end })
    commands:register("save", { description = "Save", run = function() setup.ran = "save" end })
    return tui.widgets.CommandPalette.new{
      commands = commands,
      on_run = function(command) setup.selected = command.name end,
      on_close = function() setup.closed = true end,
    }
  end

  t.it("filters as the query is typed and navigates with the arrows", function()
    local state = {}
    local widget = palette(state)
    t.eq(#widget.matches, 3)
    widget:on_key({ type = "key", key = "o", text = "o" })
    t.eq(#widget.matches, 2)
    widget:on_key({ type = "key", key = "down" })
    t.eq(widget.selected, 2)
    widget:on_key({ type = "key", key = "down" })
    t.eq(widget.selected, 1, "wraps around")
    widget:on_key({ type = "key", key = "up" })
    t.eq(widget.selected, 2, "wraps backwards")
  end)

  t.it("runs the selected command and closes", function()
    local state = {}
    local widget = palette(state)
    widget:on_key({ type = "key", key = "s", text = "s" })
    t.eq(#widget.matches, 1)
    widget:on_key({ type = "key", key = "enter" })
    t.eq(state.selected, "save")
    t.eq(state.ran, "save")
    t.ok(state.closed)
  end)

  t.it("escape closes without running anything", function()
    local state = {}
    local widget = palette(state)
    widget:on_key({ type = "key", key = "escape" })
    t.ok(state.closed)
    t.eq(state.ran, nil)
  end)

  t.it("backspace removes one whole UTF-8 character", function()
    local state = {}
    local widget = palette(state)
    widget:set_query("é")
    widget:on_key({ type = "key", key = "backspace" })
    t.eq(widget.query, "")
  end)

  t.it("draws the input and the matches", function()
    local state = {}
    local widget = palette(state)
    local screen = tui.screen.new(40, 8)
    widget:layout{ x = 1, y = 1, w = 40, h = 8 }
    widget:draw(screen)
    local text = screen:to_string()
    t.contains(text, "▶ file: Open a file")
    t.contains(text, "Save")
  end)
end)
