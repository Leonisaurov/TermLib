local t = require("harness")
local tui = require("termlib")

local function app_with(keys, build, opts)
  opts = opts or {}
  local box = tui.box{ border = "single", padding = 1 }
  local widgets = build(box)
  local app = t.run_app{
    keys = keys,
    width = opts.width or 40,
    height = opts.height or 10,
    root = box,
    quit_on_ctrl_c = opts.quit_on_ctrl_c,
  }
  return app, widgets, box
end

t.describe("app", function()
  t.it("runs headless and captures the final frame", function()
    local app = t.run_app{
      keys = {},
      width = 20,
      height = 4,
      root = tui.box{ border = "single" },
    }
    t.contains(app.last_plain, "┌")
    t.contains(app.last_plain, "└")
  end)

  t.it("focuses the first widget and tabs through the ring", function()
    local app, w = app_with({ "tab", "tab" }, function(box)
      local first = box:add(tui.button("first"))
      local second = box:add(tui.button("second"))
      local third = box:add(tui.button("third"))
      return { first, second, third }
    end)
    t.eq(app.focus_index, 3)
    t.ok(w[3].focused)
  end)

  t.it("types into the focused input and submits", function()
    local submitted
    local app, w = app_with({ "h", "i", "enter" }, function(box)
      return { box:add(tui.input{ on_submit = function(v) submitted = v end }) }
    end)
    t.eq(w[1].value, "hi")
    t.eq(submitted, "hi")
  end)

  t.it("clicks a button with the mouse", function()
    local clicks = 0
    local box = tui.box{}
    local button = box:add(tui.button{ text = "go", on_click = function() clicks = clicks + 1 end })
    box:layout{ x = 1, y = 1, w = 30, h = 6 }
    t.run_app{
      keys = { "\27[<0;" .. (button.x + 1) .. ";" .. button.y .. "M" },
      width = 30,
      height = 6,
      root = box,
    }
    t.eq(clicks, 1)
  end)

  t.it("quits on Ctrl+C by default", function()
    local app = t.run_app{
      keys = { "ctrl+c" },
      root = tui.label("x"),
    }
    t.eq(app.running, false)
  end)

  t.it("can disable Ctrl+C quitting", function()
    local seen
    local terminal = tui.terminal.new{
      backend = "headless", script = { "ctrl+c" }, width = 20, height = 5,
    }
    local app = tui.app{
      terminal = terminal,
      quit_on_ctrl_c = false,
      on_key = function(ev) seen = ev end,
    }
    app:set_root(tui.label("x"))
    app:run()
    t.ok(seen)
    t.eq(seen.key, "c")
    t.eq(seen.ctrl, true)
  end)

  t.it("relayouts on resize", function()
    local size = { 20, 5 }
    local terminal = tui.terminal.new{
      backend = "headless",
      script = {},
      size = function() return size[1], size[2] end,
    }
    local app = tui.app{ terminal = terminal }
    local label = app:set_root(tui.label("x"))
    t.eq(label.w, 20)
    size[1], size[2] = 30, 8
    app:relayout()
    t.eq(label.w, 30)
    t.eq(label.h, 8)
  end)

  t.it("schedules after/every timers", function()
    local fired = 0
    local terminal = tui.terminal.new{
      backend = "headless",
      script = { "", "", "", "", "" },
      width = 20,
      height = 5,
    }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.label("x"))
    app:after(150, function() fired = fired + 1 end)
    app:run()
    t.eq(fired, 1)
  end)

  t.it("closes a dialog with escape even when a child has focus", function()
    local terminal = tui.terminal.new{
      backend = "headless", script = { "escape" }, width = 40, height = 10,
    }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.label("x"))
    local dialog = tui.dialog{ title = "T", content = tui.list{ items = { "a", "b" } } }
    dialog:open(app)
    t.eq(#app.layers, 1)
    app:run()
    t.eq(#app.layers, 0)
  end)

  t.it("dispatches paste events to the focused widget", function()
    local text
    local app, w = app_with({ "\27[200~hello\27[201~" }, function(box)
      return { box:add(tui.textarea{ on_change = function(v) text = v end }) }
    end)
    t.eq(text, "hello")
  end)
end)
