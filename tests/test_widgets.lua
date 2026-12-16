local t = require("harness")
local tui = require("termlib")

local function key(k, extra)
  local ev = { type = "key", key = k }
  if extra then for kk, vv in pairs(extra) do ev[kk] = vv end end
  return ev
end

t.describe("box layout", function()
  t.it("stacks children and gives flex space to flexible ones", function()
    local box = tui.box{ border = "single", padding = 1, width = 30 }
    local label = box:add(tui.label("hello"))
    local list = box:add(tui.list{ items = { "a", "b", "c" }, flex = 1 })
    box:layout{ x = 1, y = 1, w = 30, h = 12 }
    t.eq(label.y, 3) -- border + padding
    t.eq(list.y, 4)
    t.eq(list.h, 7)
    t.eq(list.w, 26)
  end)

  t.it("lays out rows", function()
    local box = tui.box{ direction = "row" }
    local a = box:add(tui.label("a"))
    local b = box:add(tui.label("b"))
    box:layout{ x = 1, y = 1, w = 20, h = 5 }
    t.eq(a.x, 1)
    t.eq(b.x, 2)
    t.eq(a.h, 5)
  end)

  t.it("computes content rect with border and padding", function()
    local box = tui.box{ border = "rounded", padding = { l = 2, r = 1, t = 1, b = 3 } }
    box:layout{ x = 5, y = 5, w = 20, h = 10 }
    local cr = box:content_rect()
    t.eq(cr.x, 8)
    t.eq(cr.y, 7)
    t.eq(cr.w, 15)
    t.eq(cr.h, 4)
  end)

  t.it("measures preferred size", function()
    local box = tui.box{ border = "single", padding = 1 }
    box:add(tui.label("hello"))
    box:add(tui.label("world!"))
    local w, h = box:preferred_size(80, 24)
    t.eq(w, 10) -- longest line 6 + 2 padding + 2 border
    t.eq(h, 6)  -- 2 lines + 2 padding + 2 border
  end)
end)

t.describe("focus", function()
  t.it("collects focusable widgets in tree order", function()
    local box = tui.box{}
    local b1 = box:add(tui.button("one"))
    local input = box:add(tui.input{})
    local b2 = box:add(tui.button("two"))
    local list = {}
    box:collect_focusables(list)
    t.eq(#list, 3)
    t.eq(list[1], b1)
    t.eq(list[2], input)
    t.eq(list[3], b2)
  end)

  t.it("skips hidden widgets", function()
    local box = tui.box{}
    box:add(tui.button("one"))
    box:add(tui.button{ text = "hidden", visible = false })
    local list = {}
    box:collect_focusables(list)
    t.eq(#list, 1)
  end)
end)

t.describe("button", function()
  t.it("activates on Enter and Space", function()
    local clicks = 0
    local button = tui.button{ text = "ok", on_click = function() clicks = clicks + 1 end }
    t.ok(button:on_key(key("enter")))
    t.ok(button:on_key(key("space")))
    t.eq(clicks, 2)
  end)

  t.it("activates on left click", function()
    local clicks = 0
    local button = tui.button{ text = "ok", on_click = function() clicks = clicks + 1 end }
    t.ok(button:on_mouse({ type = "mouse", button = "left", action = "press" }))
    t.eq(clicks, 1)
  end)
end)

t.describe("input widget", function()
  t.it("types, edits and reports changes", function()
    local changes = {}
    local input = tui.input{ on_change = function(v) changes[#changes + 1] = v end }
    input:on_key(key("h", { text = "h" }))
    input:on_key(key("i", { text = "i" }))
    t.eq(input.value, "hi")
    input:on_key(key("left"))
    input:on_key(key("backspace"))
    t.eq(input.value, "i")
    input:on_key(key("end"))
    input:on_key(key("!", { text = "!" }))
    t.eq(input.value, "i!")
    t.eq(changes[#changes], "i!")
  end)

  t.it("submits on Enter", function()
    local submitted
    local input = tui.input{ value = "hi", on_submit = function(v) submitted = v end }
    input:on_key(key("enter"))
    t.eq(submitted, "hi")
  end)

  t.it("supports Ctrl+A/E/U/K/W", function()
    local input = tui.input{ value = "hello world" }
    input:on_key(key("w", { ctrl = true }))
    t.eq(input.value, "hello ")
    input:on_key(key("a", { ctrl = true }))
    input:on_key(key("x", { text = "X" }))
    t.eq(input.value, "Xhello ")
    input:on_key(key("e", { ctrl = true }))
    input:on_key(key("u", { ctrl = true }))
    t.eq(input.value, "")
    input:on_key(key("y", { text = "y" }))
    t.eq(input.value, "y")
  end)

  t.it("honors max_length", function()
    local input = tui.input{ max_length = 2 }
    for _, ch in ipairs({ "a", "b", "c" }) do input:on_key(key(ch, { text = ch })) end
    t.eq(input.value, "ab")
  end)

  t.it("masks the value when drawing", function()
    local screen = tui.screen.new(10, 1)
    local input = tui.input{ value = "secret", mask = "*" }
    input:layout{ x = 1, y = 1, w = 10, h = 1 }
    input:draw(screen)
    t.eq(screen:to_string(), "******")
  end)
end)

t.describe("list widget", function()
  t.it("moves the selection and fires callbacks", function()
    local selected
    local list = tui.list{
      items = { "a", "b", "c" },
      on_select = function(item) selected = item end,
    }
    list:on_key(key("down"))
    t.eq(list.selected, 2)
    list:on_key(key("end"))
    t.eq(list.selected, 3)
    list:on_key(key("enter"))
    t.eq(selected, "c")
  end)

  t.it("clamps the selection", function()
    local list = tui.list{ items = { "a" } }
    list:on_key(key("up"))
    t.eq(list.selected, 1)
    list:on_key(key("down"))
    t.eq(list.selected, 1)
  end)

  t.it("never emits control sequences from items", function()
    local screen = tui.screen.new(20, 1)
    local list = tui.list{ items = { "evil \27[31mred" } }
    list:layout{ x = 1, y = 1, w = 20, h = 1 }
    list:draw(screen)
    local text = screen:to_string()
    t.not_contains(text, "\27")
    t.contains(text, "·[31mred")
  end)
end)

t.describe("menu widget", function()
  t.it("activates hotkeys", function()
    local ran
    local menu = tui.menu{ items = {
      { label = "Open", key = "o", action = function() ran = "open" end },
      { label = "Quit", key = "q", action = function() ran = "quit" end },
    } }
    menu:on_key(key("q", { text = "q" }))
    t.eq(ran, "quit")
  end)
end)

t.describe("checkbox", function()
  t.it("toggles with space and reports it", function()
    local state
    local box = tui.checkbox{ label = "agree", on_toggle = function(v) state = v end }
    box:on_key(key("space"))
    t.eq(box.checked, true)
    t.eq(state, true)
    box:on_key(key("space"))
    t.eq(box.checked, false)
  end)
end)

t.describe("table widget", function()
  t.it("moves the row selection", function()
    local selected
    local table_w = tui.table{
      columns = { "Name", { title = "N", width = 3 } },
      rows = { { "a", 1 }, { "b", 2 }, { "c", 3 } },
      on_select = function(row) selected = row[1] end,
    }
    table_w:on_key(key("down"))
    t.eq(table_w.selected, 2)
    table_w:on_key(key("enter"))
    t.eq(selected, "b")
  end)
end)

t.describe("progress", function()
  t.it("clamps values and draws", function()
    local screen = tui.screen.new(12, 1)
    local p = tui.progress{ value = 2 }
    p:layout{ x = 1, y = 1, w = 12, h = 1 }
    p:draw(screen)
    t.contains(screen:to_string(), "100%")
    p:set(-1)
    t.eq(p.value, 0)
  end)
end)
