-- Accessibility matrix (headless): keyboard-only navigation, focus order and
-- visibility, non-color indicators, high contrast and tiny terminals for the
-- app-style consumers. Studio and Notes are PTY-driven: see
-- docs/accessibility.md for what is covered where.
local t = require("harness")
local tui = require("termlib")
local db_fixture = require("db_fixture")
local explorer_mod = require("dbexplorer.app")
local viewer_mod = require("logviewer.app")

local function headless(opts)
  opts = opts or {}
  return tui.app{
    terminal = tui.terminal.new{
      backend = "headless", script = {},
      width = opts.width or 100, height = opts.height or 30,
    },
    theme = opts.theme,
  }
end

local function frame(app)
  app:relayout()
  app:draw()
  return app.last_plain or ""
end

local function focusables(app)
  app:refresh_focusables()
  return app:collect_focusables()
end

--- Tab through one full cycle; returns the focusable list and visit counts.
local function cycle(app, key)
  local list = focusables(app)
  local seen = {}
  for _ = 1, #list do
    app:dispatch{ type = "key", key = key or "tab" }
    local widget = app.focusables[app.focus_index]
    seen[widget] = (seen[widget] or 0) + 1
  end
  return list, seen
end

local function assert_cycle(app)
  local list = focusables(app)
  t.ok(#list >= 6, "expected a real focus order, got " .. #list)
  local start = app.focus_index
  local _, seen = cycle(app)
  for _, widget in ipairs(list) do
    t.eq(seen[widget], 1, (widget.__name or "?") .. " was not visited exactly once")
  end
  t.eq(app.focus_index, start, "the cycle did not return to the start")
  -- reverse navigation from any point reaches the previous widget
  app:focus_next(-1)
  t.eq(app.focus_index, start == 1 and #list or start - 1, "backtab did not go back")
  app:focus_next(1)
  t.eq(app.focus_index, start)
end

--- Every SGR string rendered on screen, to prove focus changes something.
local function sgr_set(app)
  local set = {}
  for y = 1, app.height do
    for x = 1, app.width do
      local cell = app.front and app.front:get(x, y)
      if cell then set[cell.s] = true end
    end
  end
  return set
end

--- Focus must add at least one style that carries a non-color attribute
-- (bold=1, underline=4 or reverse=7), not merely a different color code.
local function assert_focus_visible(app, focused_widget, other_widget)
  app:focus_widget(focused_widget)
  frame(app)
  local focused = sgr_set(app)
  app:focus_widget(other_widget)
  frame(app)
  local unfocused = sgr_set(app)
  local found
  for sgr in pairs(focused) do
    if not unfocused[sgr] and sgr:match("[147]") then found = sgr end
  end
  t.ok(found, "no non-color focus indicator appeared ("
    .. (focused_widget.__name or "?") .. ")")
end

local function log_fixture(count)
  local path = os.tmpname()
  os.remove(path)
  local file = assert(io.open(path, "wb"))
  local levels = { "INFO", "DEBUG", "WARN", "ERROR", "TRACE" }
  for i = 1, count do
    file:write(string.format("%s line %d payload=%d\n", levels[(i % 5) + 1], i, i * 3))
  end
  file:close()
  return path
end

local function drain(viewer, limit)
  for _ = 1, limit or 500 do
    viewer:tick()
    local indexed, size = viewer.logfile:indexed()
    if indexed >= size and not (viewer.scanner and not viewer.scanner:done()) then return end
  end
  error("drain did not finish")
end

t.describe("accessibility", function()
  t.it("high-contrast theme covers every role with non-color cues", function()
    local default = tui.theme.default()
    local high = tui.theme.high_contrast()
    for role in pairs(default) do t.ok(high[role], "missing role " .. role) end
    for _, role in ipairs({ "list_selected_focused", "table_selected_focused",
        "tree_selected_focused", "button_focused", "tab_active" }) do
      local st = high[role]
      t.ok(st.underline or st.reverse, role .. " relies on color alone")
    end
    local app = headless{ theme = tui.theme.high_contrast() }
    local label = tui.label{ text = "high contrast" }
    app:set_root(label)
    t.contains(frame(app), "high contrast")
  end)

  t.it("DB Explorer: keyboard-only focus cycle and visible focus", function()
    if not db_fixture.available() then t.skip("sqlite3 CLI not installed") end
    local app = headless()
    local explorer = explorer_mod.new{ app = app, readonly = true }
    explorer:open(db_fixture.shared())
    explorer:wait_jobs()
    explorer:load_table("items")
    explorer:wait_jobs()
    assert_cycle(app)

    -- focus visibility: focusing the grid adds a bold/underline/reverse style
    assert_focus_visible(app, explorer.grid, explorer.filter_input)

    -- non-color indicators in plain text
    local text = frame(app)
    t.contains(text, "RO") -- read-only mode is a word, not just a color
    explorer:dispose()
  end)

  t.it("DB Explorer: tiny terminals still render", function()
    if not db_fixture.available() then t.skip("sqlite3 CLI not installed") end
    for _, size in ipairs({ { 40, 12 }, { 30, 8 }, { 20, 5 } }) do
      local app = headless{ width = size[1], height = size[2] }
      local explorer = explorer_mod.new{ app = app, readonly = true }
      explorer:open(db_fixture.shared())
      explorer:wait_jobs()
      explorer:load_table("items")
      explorer:wait_jobs()
      local ok, text = pcall(frame, app)
      t.ok(ok, string.format("%dx%d failed: %s", size[1], size[2], tostring(text)))
      explorer:dispose()
    end
  end)

  t.it("Log Viewer: keyboard-only filter and visible focus", function()
    local path = log_fixture(100)
    local app = headless()
    local viewer = viewer_mod.new{ app = app, file = path }
    drain(viewer)
    assert_cycle(app)

    -- Ctrl-F focuses the filter, typing goes through the real key path,
    -- Enter applies it: no mouse involved
    app:dispatch{ type = "key", key = "f", ctrl = true }
    t.eq(app:get_focused(), viewer.filter_input)
    for char in ("ERROR"):gmatch(".") do
      app:dispatch{ type = "key", key = char, text = char }
    end
    app:dispatch{ type = "key", key = "enter" }
    drain(viewer)
    t.eq(viewer:view_count(), 20)

    -- the search box and its highlight are keyboard reachable too
    app:dispatch{ type = "key", key = "s", ctrl = true }
    t.eq(app:get_focused(), viewer.search_input)
    viewer:dispose()
    os.remove(path)
  end)

  t.it("Log Viewer: bookmarks and selection are not color-only", function()
    local path = log_fixture(50)
    local app = headless()
    local viewer = viewer_mod.new{ app = app, file = path }
    drain(viewer)
    viewer.log_list:select(3)
    viewer:toggle_bookmark()
    local text = frame(app)
    t.contains(text, "★")   -- bookmark marker
    t.contains(text, "▸")   -- selection marker
    viewer:dispose()
    os.remove(path)
  end)

  t.it("Log Viewer: tiny terminals still render", function()
    local path = log_fixture(100)
    for _, size in ipairs({ { 40, 12 }, { 30, 8 }, { 20, 5 } }) do
      local app = headless{ width = size[1], height = size[2] }
      local viewer = viewer_mod.new{ app = app, file = path }
      drain(viewer)
      local ok, text = pcall(frame, app)
      t.ok(ok, string.format("%dx%d failed: %s", size[1], size[2], tostring(text)))
      viewer:dispose()
    end
    os.remove(path)
  end)
end)
