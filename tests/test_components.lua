-- Virtualized components: DataGrid, VirtualList and lazy TreeView.
local t = require("harness")
local tui = require("termlib")

local function key(k, extra)
  local ev = { type = "key", key = k }
  if extra then for kk, vv in pairs(extra) do ev[kk] = vv end end
  return ev
end

local function mouse(button, x, y)
  return { type = "mouse", button = button, action = "press", x = x, y = y }
end

local function render(widget, w, h)
  widget:layout{ x = 1, y = 1, w = w, h = h }
  local screen = tui.screen.new(w, h)
  screen:clear()
  widget:draw(screen)
  return screen, screen:to_string()
end

t.describe("datagrid", function()
  t.it("requests only the visible cells of a huge source", function()
    local requested = {}
    local grid = tui.datagrid{
      columns = { { title = "id", width = 6 }, { title = "value" } },
      source = {
        count = function() return 1000000 end,
        cell = function(row, col)
          requested[row] = true
          return "r" .. row .. "c" .. col
        end,
      },
    }
    local _, text = render(grid, 40, 8)
    t.contains(text, "r1c1")
    local max_row = 0
    local rows = 0
    for row in pairs(requested) do
      max_row = math.max(max_row, row)
      rows = rows + 1
    end
    t.ok(rows <= 6, "requested " .. rows .. " rows for 6 visible")
    t.eq(max_row, 6)
  end)

  t.it("scrolls to the selection without materializing the middle", function()
    local requested = {}
    local grid = tui.datagrid{
      columns = { { title = "id", width = 12 } },
      source = {
        count = function() return 1000000 end,
        cell = function(row)
          requested[row] = true
          return "row " .. row
        end,
      },
    }
    render(grid, 30, 6)
    requested = {}
    grid:select(500000)
    local _, text = render(grid, 30, 6)
    t.contains(text, "row 500000")
    local rows = 0
    for row in pairs(requested) do
      rows = rows + 1
      t.ok(math.abs(row - 500000) <= 6, "requested far row " .. row)
    end
    t.ok(rows <= 6)
  end)

  t.it("navigates by keyboard and reports changes", function()
    local changes = {}
    local grid = tui.datagrid{
      columns = { { title = "n" } },
      source = { count = function() return 100 end, cell = function(row) return tostring(row) end },
      on_change = function(row) changes[#changes + 1] = row end,
    }
    render(grid, 20, 5)
    t.ok(grid:on_key(key("down")))
    t.ok(grid:on_key(key("down")))
    t.eq(grid.selected, 3)
    t.ok(grid:on_key(key("pagedown")))
    t.eq(grid.selected, 6) -- 3 + visible rows (3 after the header)
    t.ok(grid:on_key(key("end")))
    t.eq(grid.selected, 100)
    t.ok(grid:on_key(key("home")))
    t.eq(grid.selected, 1)
    t.eq(#changes, 5)
  end)

  t.it("sorts on header click, toggling direction", function()
    local sorted = {}
    local grid = tui.datagrid{
      columns = { { title = "a", width = 4 }, { title = "b", width = 4 } },
      source = { count = function() return 10 end, cell = function() return "x" end },
      on_sort = function(column, direction) sorted[#sorted + 1] = column .. ":" .. direction end,
    }
    render(grid, 20, 5)
    grid:on_mouse(mouse("left", 1, 1))
    grid:on_mouse(mouse("left", 1, 1))
    grid:on_mouse(mouse("left", 7, 1))
    t.eq(table.concat(sorted, ","), "1:asc,1:desc,2:asc")
  end)

  t.it("scrolls horizontally by column", function()
    local columns = {}
    for i = 1, 10 do columns[i] = { title = "c" .. i, width = 5 } end
    local grid = tui.datagrid{
      columns = columns,
      source = { count = function() return 1 end, cell = function(_, col) return "v" .. col end },
    }
    local _, text = render(grid, 12, 4)
    t.contains(text, "v1")
    t.eq(grid.first_col, 1)
    for _ = 1, 6 do grid:on_key(key("right")) end
    local _, text2 = render(grid, 12, 4)
    t.ok(grid.first_col > 1, "first column did not move")
    t.contains(text2, "v7")
  end)

  t.it("selects rows with the mouse and the wheel", function()
    local grid = tui.datagrid{
      columns = { { title = "n" } },
      source = { count = function() return 50 end, cell = function(row) return tostring(row) end },
    }
    render(grid, 20, 6)
    grid:on_mouse(mouse("left", 1, 5)) -- third visible row (two header lines)
    t.eq(grid.selected, 3)
    grid:on_mouse(mouse("wheel_down", 1, 4))
    t.eq(grid.selected, 4)
  end)

  t.it("renders a single line: control characters are made visible", function()
    local grid = tui.datagrid{
      columns = { { title = "text", width = 20 } },
      source = {
        count = function() return 1 end,
        cell = function() return "a\nb\tc\0d" end,
      },
    }
    local _, text = render(grid, 30, 4)
    t.contains(text, "a␤b→c·d")
  end)

  t.it("shows a placeholder for an empty source", function()
    local grid = tui.datagrid{
      columns = { { title = "n" } },
      source = { count = function() return 0 end, cell = function() return "" end },
      empty_text = "nothing here",
    }
    local _, text = render(grid, 30, 4)
    t.contains(text, "nothing here")
  end)

  t.it("keeps wide characters aligned inside a column", function()
    local grid = tui.datagrid{
      columns = { { title = "name", width = 8 } },
      source = { count = function() return 1 end, cell = function() return "日本語x" end },
    }
    local _, text = render(grid, 20, 4)
    t.contains(text, "日本語x")
  end)

  t.it("marks the focused cell without relying on color alone", function()
    local grid = tui.datagrid{
      columns = { { title = "a", width = 4 }, { title = "b", width = 4 } },
      source = { count = function() return 2 end, cell = function(row, col) return row .. "" .. col end },
    }
    grid.focused = true
    local screen = render(grid, 20, 5)
    local row = screen.cells[3]
    local styles = {}
    for x = 1, 10 do styles[row[x].s] = true end
    local distinct = 0
    for _ in pairs(styles) do distinct = distinct + 1 end
    t.ok(distinct >= 2, "the selected cell is not visually distinct")
  end)
end)

t.describe("virtuallist", function()
  t.it("requests only the visible lines", function()
    local requested = {}
    local list = tui.virtuallist{
      source = {
        count = function() return 1000000 end,
        line = function(index) requested[index] = true; return "line " .. index end,
      },
    }
    local _, text = render(list, 24, 5)
    t.contains(text, "line 1")
    local count = 0
    for index in pairs(requested) do
      count = count + 1
      t.ok(index <= 5)
    end
    t.eq(count, 5)
  end)

  t.it("navigates and keeps the selection visible", function()
    local changes = {}
    local list = tui.virtuallist{
      source = { count = function() return 1000 end, line = function(i) return "l" .. i end },
      on_change = function(i) changes[#changes + 1] = i end,
    }
    render(list, 20, 4)
    list:on_key(key("down"))
    list:on_key(key("pagedown"))
    t.eq(list.selected, 6)
    list:on_key(key("end"))
    local _, text = render(list, 20, 4)
    t.contains(text, "l1000")
    t.eq(#changes, 3)
  end)

  t.it("routes unknown keys to the app callback", function()
    local handled = {}
    local list = tui.virtuallist{
      source = { count = function() return 10 end, line = function(i) return tostring(i) end },
      on_key = function(ev) handled[#handled + 1] = ev.key; return true end,
    }
    render(list, 20, 4)
    t.ok(list:on_key(key("f")))
    t.eq(handled[1], "f")
  end)
end)

t.describe("treeview lazy", function()
  t.it("evaluates children once on first expansion", function()
    local calls, expanded = 0, {}
    local node = {
      text = "db",
      children = function()
        calls = calls + 1
        return { { text = "table_a" }, { text = "table_b" } }
      end,
    }
    local tree = tui.treeview{
      nodes = { node },
      on_expand = function(n, children) expanded[#expanded + 1] = #children end,
    }
    render(tree, 30, 8)
    t.eq(#tree.rows, 1)
    tree:on_key(key("right"))
    t.eq(calls, 1)
    t.eq(#tree.rows, 3)
    tree:on_key(key("left"))
    tree:on_key(key("right"))
    t.eq(calls, 1, "children were evaluated twice")
    t.eq(expanded[1], 2)
  end)

  t.it("keeps plain array children working", function()
    local tree = tui.treeview{
      nodes = { { text = "root", expanded = true, children = { { text = "leaf" } } } },
    }
    render(tree, 20, 5)
    t.eq(#tree.rows, 2)
  end)
end)

t.describe("form", function()
  t.it("collects values from different field widgets", function()
    local form = tui.form{
      fields = {
        { name = "text", label = "Text", widget = tui.input{ value = "abc" } },
        { name = "flag", label = "Flag", widget = tui.checkbox{ checked = true } },
        { name = "choice", label = "Choice", widget = tui.select{ options = { "one", "two" }, selected = 2 } },
      },
    }
    local values = form:values()
    t.eq(values.text, "abc")
    t.eq(values.flag, true)
    t.eq(values.choice, "two")
  end)

  t.it("validates required and custom rules and shows the errors", function()
    local submitted
    local form = tui.form{
      fields = {
        { name = "name", label = "Name", widget = tui.input{ value = "" }, required = true },
        { name = "age", label = "Age", widget = tui.input{ value = "12" },
          validate = function(v) if tonumber(v) and tonumber(v) < 18 then return "must be 18+" end end },
      },
      on_submit = function(values) submitted = values end,
    }
    local ok, errors = form:validate()
    t.not_ok(ok)
    t.eq(errors.name, "required")
    t.eq(errors.age, "must be 18+")
    t.not_ok(form:submit())
    t.eq(submitted, nil)

    form:widget("name"):set_value("Lua")
    form:widget("age"):set_value("30")
    t.ok(form:submit())
    t.eq(submitted.name, "Lua")
    t.eq(submitted.age, "30")
    t.eq(#form.errors, 0)
  end)

  t.it("clears an error once the value is fixed", function()
    local form = tui.form{
      fields = { { name = "x", label = "X", widget = tui.input{}, required = true } },
    }
    t.not_ok(form:validate())
    t.ok(form.errors.x)
    form:widget("x"):set_value("value")
    t.ok(form:validate())
    t.not_ok(form.errors.x)
  end)
end)

t.describe("dock", function()
  t.it("places panels in areas and switches them", function()
    local data, query = tui.label("data"), tui.label("query")
    local dock = tui.dock{
      left = 10, bottom = 3,
      panels = {
        { id = "objects", title = "Objects", area = "left", widget = tui.label("objects") },
        { id = "data", title = "Data", area = "center", widget = data },
        { id = "query", title = "Query", area = "center", widget = query },
        { id = "messages", title = "Messages", area = "bottom", widget = tui.label("messages") },
      },
    }
    dock:layout{ x = 1, y = 1, w = 50, h = 20 }
    t.eq(dock.areas.left.tabs.w, 10)
    t.eq(dock.areas.bottom.tabs.h, 3)
    t.eq(dock.areas.center.tabs.w, 40)
    t.eq(dock.areas.center.tabs.h, 17)
    t.eq(#dock.areas.center.tabs.tabs, 2)
    t.eq(dock.areas.center.tabs.active, 2)
    t.eq(query.visible, true)
    t.eq(data.visible, false)
  end)

  t.it("hides without destroying and shows again", function()
    local page = tui.label("page")
    local dock = tui.dock{
      left = 10,
      panels = { { id = "p", title = "P", area = "left", widget = page } },
    }
    dock:layout{ x = 1, y = 1, w = 40, h = 10 }
    t.ok(dock:hide("p"))
    t.eq(#dock.areas.left.tabs.tabs, 0)
    t.eq(page.visible, false)
    t.eq(page.parent, nil)
    t.ok(dock:show("p"))
    t.eq(#dock.areas.left.tabs.tabs, 1)
    t.eq(page.visible, true)
    t.ok(dock:toggle("p"))
    t.not_ok(dock:panel("p").visible)
  end)

  t.it("resizes an area within bounds", function()
    local dock = tui.dock{ left = 10, panels = {} }
    dock:layout{ x = 1, y = 1, w = 40, h = 10 }
    dock:resize("left", 4)
    t.eq(dock:area_size("left"), 14)
    dock:resize("left", -100)
    t.eq(dock:area_size("left"), 0)
    dock:resize("center", 5) -- center cannot be resized
    t.eq(dock:area_size("center"), 0)
  end)
end)

t.describe("context menu", function()
  local function app_with_root()
    local terminal = tui.terminal.new{ backend = "headless", script = {}, width = 40, height = 10 }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.box{})
    return app
  end

  t.it("opens at a position, activates an item and closes", function()
    local chosen
    local menu = tui.contextmenu{
      items = { { label = "Open", action = function() chosen = "open" end },
                { label = "Close", action = function() chosen = "close" end } },
    }
    local app = app_with_root()
    menu:open(app, 5, 3)
    t.eq(app:top_layer().widget, menu)
    menu:layout{ x = 1, y = 1, w = 40, h = 10 }
    t.eq(menu.popup.x, 5)
    t.eq(menu.popup.y, 3)
    menu:on_key(key("down"))
    menu:on_key(key("enter"))
    t.eq(chosen, "close")
    t.eq(app:top_layer(), nil)
  end)

  t.it("closes on escape and on a click outside", function()
    local menu = tui.contextmenu{ items = { "one" } }
    local app = app_with_root()
    menu:open(app, 5, 3)
    menu:layout{ x = 1, y = 1, w = 40, h = 10 }
    t.ok(menu:on_key(key("escape")))
    t.eq(app:top_layer(), nil)

    menu:open(app, 5, 3)
    menu:layout{ x = 1, y = 1, w = 40, h = 10 }
    t.ok(menu:on_mouse(mouse("left", 30, 9)))
    t.eq(app:top_layer(), nil)
  end)
end)

t.describe("notifications", function()
  local function fake_app()
    local timers = {}
    local app = {
      every = function(_, ms, fn) timers[#timers + 1] = { ms = ms, fn = fn }; return #timers end,
      cancel = function(_, id) timers[id] = nil end,
      invalidate = function() end,
    }
    return app, timers
  end

  t.it("stacks, bounds and expires messages", function()
    local app, timers = fake_app()
    local notifications = tui.notifications{ max_items = 2, timeout = 500 }
    notifications.app = app
    notifications:on_mount()
    t.eq(#timers, 1)
    notifications:notify("one")
    notifications:notify("two", "success")
    notifications:notify("three", "error")
    t.eq(notifications:count(), 2)
    t.eq(notifications.items[1].message, "two")
    t.eq(notifications.items[2].level, "error")
    for _ = 1, 2 do timers[1].fn() end
    t.eq(notifications:count(), 0)
    notifications:clear()
  end)

  t.it("draws a symbol per level, not only a color", function()
    local notifications = tui.notifications{}
    notifications:notify("ok", "success")
    notifications:notify("bad", "error")
    notifications:layout{ x = 1, y = 1, w = 20, h = 2 }
    local screen = tui.screen.new(20, 2)
    screen:clear()
    notifications:draw(screen)
    local text = screen:to_string()
    t.contains(text, "✓ ok")
    t.contains(text, "✗ bad")
  end)
end)

t.describe("file picker", function()
  t.it("lists, filters and chooses a file", function()
    local chosen
    local picker = tui.filepicker{
      start = "tests",
      extensions = { "lua" },
      on_select = function(path) chosen = path end,
    }
    local terminal = tui.terminal.new{ backend = "headless", script = {}, width = 80, height = 24 }
    local app = tui.app{ terminal = terminal }
    app:set_root(tui.box{})
    picker:open(app)
    picker.layout_hack = true
    app:relayout()
    t.eq(app:top_layer().widget, picker)
    picker.filter_input:set_value("pty_test")
    picker.filter_input.on_change("pty_test")
    t.eq(#picker.explorer.entries, 1)
    t.eq(picker.explorer.entries[1].name, "pty_test.py")
    picker:choose(picker.explorer.entries[1].path)
    t.eq(chosen, "tests/pty_test.py")
    t.eq(app:top_layer(), nil)
  end)
end)

t.describe("diff view", function()
  t.it("finds added and removed lines", function()
    local ops = tui.widgets.DiffView.line_ops({ "a", "b", "c" }, { "a", "x", "c" })
    local text = {}
    for _, op in ipairs(ops) do text[#text + 1] = op.tag .. op.text end
    t.eq(table.concat(text, ","), " a,-b,+x, c")
  end)

  t.it("navigates hunks and reports stats", function()
    local diff = tui.diffview{
      old = "1\n2\n3\n4\n5\n6\n7\n8\n9\n10\n11\n12",
      new = "1\nTWO\n3\n4\n5\n6\n7\n8\n9\n10\nELEVEN\n12",
    }
    local stats = diff:stats()
    t.eq(stats.added, 2)
    t.eq(stats.removed, 2)
    t.eq(stats.hunks, 2)
    t.ok(diff:next_hunk())
    t.eq(diff.hunk, 1)
    t.ok(diff:next_hunk())
    t.eq(diff.hunk, 2)
    t.ok(diff:next_hunk())
    t.eq(diff.hunk, 1) -- wraps
    t.ok(diff:prev_hunk())
    t.eq(diff.hunk, 2)
  end)

  t.it("falls back on huge inputs instead of quadratic memory", function()
    local a, b = {}, {}
    for i = 1, 5000 do a[i] = "line " .. i; b[i] = "other " .. i end
    local ops = tui.widgets.DiffView.line_ops(a, b)
    t.eq(#ops, 10000)
  end)
end)
