-- Tests for the second-generation engine: layout constraints, grid, scroll
-- viewport, split pane, clipping, layers, mouse capture and dirty regions.
local t = require("harness")
local tui = require("termlib")

local function mock_terminal(opts)
  opts = opts or {}
  local output = {}
  return {
    plain = opts.plain or false,
    timed = true,
    output = output,
    _size = opts.size or { 40, 10 },
    size = function(self) return self._size[1], self._size[2] end,
    raw = function() end,
    alt_screen = function() end,
    write = function(self, s) self.output[#self.output + 1] = s end,
    flush = function() end,
    read = function() return "" end,
    write_plain = function(self, s) output[#output + 1] = s end,
    close = function() end,
  }
end

t.describe("layout constraints", function()
  t.it("resolves numbers, percentages, auto and tables", function()
    local size = tui.size
    t.eq(size.resolve(nil, 100, 7), 7)
    t.eq(size.resolve("auto", 100, 7), 7)
    t.eq(size.resolve(30, 100, 7), 30)
    t.eq(size.resolve(300, 100, 7), 100)
    t.eq(size.resolve("25%", 100, 7), 25)
    t.eq(size.resolve({ percent = 10 }, 100, 7), 10)
    t.eq(size.resolve({ fr = 1 }, 100, 7), 7)
  end)

  t.it("clamps with min and max", function()
    t.eq(tui.size.clamp(5, 10, 20, 100), 10)
    t.eq(tui.size.clamp(25, 10, 20, 100), 20)
    t.eq(tui.size.clamp(15, 10, 20, 100), 15)
    t.eq(tui.size.clamp(500, nil, nil, 80), 80)
  end)

  t.it("applies width/height specs in a box", function()
    local box = tui.box{}
    box:add(tui.label("a"))
    local half = box:add(tui.label{ text = "b", width = "50%" })
    box:layout{ x = 1, y = 1, w = 40, h = 10 }
    t.eq(half.w, 20)
  end)

  t.it("honors min and max sizes", function()
    local box = tui.box{}
    local wide = box:add(tui.label{ text = "x", width = 30, max_width = 12 })
    local narrow = box:add(tui.label{ text = "y", width = 2, min_width = 8 })
    box:layout{ x = 1, y = 1, w = 40, h = 10 }
    t.eq(wide.w, 12)
    t.eq(narrow.w, 8)
  end)
end)

t.describe("grid", function()
  t.it("lays out equal columns and rows", function()
    local grid = tui.grid{ columns = 2 }
    local a = grid:add(tui.label("a"))
    local b = grid:add(tui.label("b"))
    local c = grid:add(tui.label("c"))
    grid:layout{ x = 1, y = 1, w = 20, h = 10 }
    t.eq(a.w, 10)
    t.eq(b.x, 11)
    t.eq(c.y, 6)
  end)

  t.it("supports fixed, fr and percent tracks", function()
    local grid = tui.grid{ columns = { 5, "1fr", "50%" }, gap = 1 }
    local a = grid:add(tui.label("a"))
    local b = grid:add(tui.label("b"))
    local c = grid:add(tui.label("c"))
    grid:layout{ x = 1, y = 1, w = 30, h = 5 }
    -- 30 - 2 gaps = 28 track space: fixed 5, percent 14, fr gets 9
    t.eq(a.w, 5)
    t.eq(b.x, 7)
    t.eq(b.w, 9)
    t.eq(c.x, 17)
    t.eq(c.w, 14)
  end)

  t.it("places children explicitly", function()
    local grid = tui.grid{ columns = 3 }
    local a = grid:add(tui.label{ text = "a", grid_row = 2, grid_col = 2 })
    grid:layout{ x = 1, y = 1, w = 30, h = 10 }
    t.eq(a.x, 11)
    t.eq(a.y, 6)
  end)
end)

t.describe("clipping", function()
  t.it("restricts writes to the clip rectangle", function()
    local s = tui.screen.new(10, 3)
    s:push_clip(3, 2, 2, 1)
    s:print(1, 2, "abcdef")
    s:print(1, 1, "top")
    s:pop_clip()
    s:print(1, 1, "top")
    t.eq(s:to_string(), "top\n  cd\n")
  end)

  t.it("intersects nested clips", function()
    local s = tui.screen.new(10, 3)
    s:push_clip(2, 1, 5, 3)
    s:push_clip(4, 1, 5, 3)
    s:print(1, 1, "abcdefgh")
    s:pop_clip()
    s:pop_clip()
    t.eq(s:to_string(), "   def\n\n")
  end)
end)

t.describe("scroll view", function()
  local function make()
    local content = tui.box{}
    for i = 1, 20 do content:add(tui.label("line " .. i)) end
    local view = tui.scrollview{ content = content }
    view:layout{ x = 1, y = 1, w = 20, h = 5 }
    return view, content
  end

  t.it("measures content and clamps scrolling", function()
    local view = make()
    t.eq(view.content_height, 20)
    t.eq(view:max_offset(), 15)
    view:scroll_to(100)
    t.eq(view.offset_y, 15)
    view:scroll_to(-5)
    t.eq(view.offset_y, 0)
  end)

  t.it("draws only the visible window", function()
    local view = make()
    local s = tui.screen.new(20, 5)
    view:scroll_to(2)
    view:draw(s)
    local text = s:to_string()
    t.not_contains(text, "line 1\n")
    t.contains(text, "line 3")
    t.contains(text, "line 7")
    t.not_contains(text, "line 8")
  end)

  t.it("scrolls with keys and wheel", function()
    local view = make()
    view:on_key({ type = "key", key = "down" })
    t.eq(view.offset_y, 1)
    view:on_key({ type = "key", key = "pagedown" })
    t.eq(view.offset_y, 6)
    view:on_key({ type = "key", key = "end" })
    t.eq(view.offset_y, 15)
    view:on_mouse({ type = "mouse", button = "wheel_up", action = "press" })
    t.eq(view.offset_y, 12)
  end)

  t.it("keeps the focused child visible", function()
    local view, content = make()
    local last = content.children[20]
    last.focused = true
    last.invalidate = function() end
    view:draw(tui.screen.new(20, 5))
    t.ok(view.offset_y > 0, "scrolled to the focused child")
  end)
end)

t.describe("split pane", function()
  t.it("splits in two panes with a divider", function()
    local first = tui.label("left")
    local second = tui.label("right")
    local split = tui.splitpane{ children = { first, second } }
    split:layout{ x = 1, y = 1, w = 21, h = 10 }
    t.eq(first.w, 10)
    t.eq(second.x, 12)
    t.eq(second.w, 10)
    t.eq(split:divider_position(), 11)
  end)

  t.it("moves the divider with keys", function()
    local split = tui.splitpane{ children = { tui.label("a"), tui.label("b") } }
    split:layout{ x = 1, y = 1, w = 21, h = 10 }
    local before = split.ratio
    split:on_key({ type = "key", key = "right" })
    t.ok(split.ratio > before)
  end)

  t.it("drags the divider with mouse capture", function()
    local captured
    local fake_app = {
      capture_mouse = function(_, w) captured = w end,
      release_mouse = function() captured = nil end,
      invalidate_rect = function() end,
    }
    local split = tui.splitpane{ children = { tui.label("a"), tui.label("b") } }
    split.app = fake_app
    split:layout{ x = 1, y = 1, w = 21, h = 10 }
    local pos = split:divider_position()
    t.ok(split:on_mouse({ type = "mouse", button = "left", action = "press", x = pos, y = 3 }))
    t.eq(captured, split)
    split:on_mouse({ type = "mouse", button = "left", action = "drag", x = 16, y = 3 })
    t.ok(split.ratio > 0.6)
    split:on_mouse({ type = "mouse", button = "left", action = "release", x = 16, y = 3 })
    t.eq(captured, nil)
  end)
end)

t.describe("app layers", function()
  t.it("traps focus in a modal layer and restores it on pop", function()
    local app = tui.app{ terminal = mock_terminal() }
    local root_button = tui.button("root")
    app:set_root(root_button)
    local layer_input = tui.input{}
    local layer_button = tui.button("layer")
    local layer = tui.box{}
    layer:add(layer_input)
    layer:add(layer_button)
    app:push_layer(layer)
    t.eq(app:get_focused(), layer_input)
    t.eq(#app.focusables, 2)
    app:pop_layer(layer)
    t.eq(app:get_focused(), root_button)
  end)

  t.it("draws layers above the root", function()
    local term = mock_terminal{ size = { 20, 5 } }
    local app = tui.app{ terminal = term }
    app:set_root(tui.box{})
    local dialog = tui.box{ border = "single", title = "Modal" }
    dialog:add(tui.label("inside"))
    app:push_layer(dialog)
    app:draw()
    local output = table.concat(term.output)
    t.contains(output, "Modal")
    t.contains(output, "inside")
  end)
end)

t.describe("mouse capture", function()
  t.it("routes mouse events to the captured widget", function()
    local app = tui.app{ terminal = mock_terminal() }
    local events = {}
    local widget = tui.box{}
    widget.on_mouse = function(_, ev) events[#events + 1] = ev.action; return true end
    app:set_root(widget)
    app:capture_mouse(widget)
    app:dispatch({ type = "mouse", button = "left", action = "drag", x = 1, y = 1 })
    t.eq(events[1], "drag")
    app:dispatch({ type = "mouse", button = "left", action = "release", x = 1, y = 1 })
    t.eq(app.mouse_capture, nil)
  end)
end)

t.describe("dirty regions", function()
  t.it("redraws only the invalidated widget", function()
    local term = mock_terminal{ size = { 40, 6 } }
    local app = tui.app{ terminal = term }
    local label1 = tui.label("first")
    local label2 = tui.label("second")
    local box = tui.box{}
    box:add(label1)
    box:add(label2)
    app:set_root(box)
    app:draw()
    term.output = {}
    app.terminal.output = term.output

    label2.text = "CHANGED"
    label2:invalidate()
    t.eq(#app.dirty_regions, 1)
    app:draw()
    local out = table.concat(term.output)
    t.contains(out, "CHANGED")
    t.not_contains(out, "first")
    t.eq(#app.dirty_regions, 0)
  end)
end)

t.describe("event capture phase", function()
  t.it("captures on ancestors before the target", function()
    local order = {}
    local app = tui.app{ terminal = mock_terminal() }
    local box = tui.box{}
    box.on_capture = function(_, ev) order[#order + 1] = "box:" .. ev.key; return false end
    local button = box:add(tui.button("b"))
    button.on_key = function(_, ev) order[#order + 1] = "button:" .. ev.key; return true end
    app:set_root(box)
    app:dispatch({ type = "key", key = "x", text = "x" })
    t.eq(order[1], "box:x")
    t.eq(order[2], "button:x")
  end)
end)
