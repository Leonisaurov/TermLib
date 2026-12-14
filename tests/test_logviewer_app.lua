-- Log Viewer UI tests: the real widget tree on a headless terminal, with the
-- app's tick() driven by the test instead of the timer.
local t = require("harness")
local tui = require("termlib")
local viewer_mod = require("logviewer.app")
local logmod = require("logviewer.logfile")

local LEVELS = { "INFO", "DEBUG", "WARN", "ERROR", "TRACE" }

local function fixture(path, count, transform)
  local file = assert(io.open(path, "wb"))
  for i = 1, count do
    local text = string.format("%s line %d ünïcode", LEVELS[(i % 5) + 1], i)
    if transform then text = transform(text, i) end
    file:write(text, "\n")
  end
  file:close()
  return path
end

local function temp_path()
  local path = os.tmpname()
  os.remove(path)
  return path
end

local function make(opts)
  opts = opts or {}
  local terminal = tui.terminal.new{
    backend = "headless", script = {},
    width = opts.width or 100, height = opts.height or 24,
  }
  local app = tui.app{ terminal = terminal }
  local viewer = viewer_mod.new{
    app = app, file = opts.file, follow = opts.follow,
    json = opts.json, max_messages = 30,
  }
  return viewer, app, terminal
end

local function frame(app)
  app:relayout()
  app:draw()
  return app.last_plain or ""
end

local function drain(viewer, max_ticks)
  for _ = 1, max_ticks or 2000 do
    viewer:tick()
    local logfile = viewer.logfile
    if not logfile then return end
    local indexed, size = logfile:indexed()
    local scanning = viewer.scanner and not viewer.scanner:done()
    if indexed >= size and not scanning and not viewer.export then return end
  end
  error("drain did not finish")
end

local function with_viewer(opts, fn)
  local viewer, app, terminal = make(opts)
  local ok, err = pcall(fn, viewer, app, terminal)
  viewer:dispose()
  if not ok then error(err, 0) end
end

t.describe("logviewer.app", function()
  t.it("opens a log and shows it in the virtual list", function()
    local path = fixture(temp_path(), 200)
    with_viewer({ file = path }, function(viewer, app)
      drain(viewer)
      t.eq(viewer:view_count(), 200)
      t.eq(viewer.log_list:count(), 200)
      local text = frame(app)
      t.contains(text, "INFO line 1")
      t.contains(text, "Log Viewer")
      t.contains(viewer.stats_label.text, "200 lines")
    end)
    os.remove(path)
  end)

  t.it("filters the view and keeps every match", function()
    local path = fixture(temp_path(), 100)
    with_viewer({ file = path }, function(viewer)
      viewer.filter_input:set_value("ERROR")
      viewer:apply_filter()
      drain(viewer)
      t.eq(viewer:view_count(), 20) -- one in five
      local source = viewer:view_source()
      for i = 1, viewer:view_count() do
        t.contains(source.line(i), "ERROR")
      end
      t.contains(viewer.stats_label.text, "matches 20")
    end)
    os.remove(path)
  end)

  t.it("combines the level filter with the text filter", function()
    local path = fixture(temp_path(), 100)
    with_viewer({ file = path }, function(viewer)
      viewer:cycle_level() -- all -> info
      viewer:cycle_level() -- info -> warn
      viewer.filter_input:set_value("line 1")
      viewer:apply_filter()
      drain(viewer)
      local source = viewer:view_source()
      for i = 1, viewer:view_count() do
        local text = source.line(i)
        t.contains(text, "line 1")
        local level = logmod.line_level(text, false)
        t.ok(logmod.LEVELS[level] >= logmod.LEVELS.warn, "level " .. tostring(level))
      end
    end)
    os.remove(path)
  end)

  t.it("highlights search matches without changing the text", function()
    local path = fixture(temp_path(), 20)
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      viewer.search_text = "error"
      local entry = viewer:view_source().line(3) -- ERROR line
      t.eq(type(entry), "table")
      t.contains(entry.text, "ERROR")
      local highlighted = 0
      for _, segment in ipairs(entry.segments) do
        if segment.style == tui.theme.get("search_match") then highlighted = highlighted + 1 end
      end
      t.eq(highlighted, 1)
      -- a line with no match stays a plain string
      t.eq(type(viewer:view_source().line(1)), "string")
    end)
    os.remove(path)
  end)

  t.it("navigates to the next search match", function()
    local path = fixture(temp_path(), 50)
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      viewer.search_text = "WARN" -- set_value does not fire on_change
      viewer.log_list:select(1)
      t.ok(viewer:find_next(1))
      t.eq(viewer.log_list.selected % 5, 2) -- WARN is LEVELS[(i % 5) + 1] at i % 5 == 2
      local first = viewer.log_list.selected
      t.ok(viewer:find_next(1))
      t.ok(viewer.log_list.selected > first)
      t.ok(viewer:find_next(-1))
      t.eq(viewer.log_list.selected, first)
    end)
    os.remove(path)
  end)

  t.it("bookmarks lines and jumps between them", function()
    local path = fixture(temp_path(), 30)
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      viewer.log_list:select(5)
      viewer:toggle_bookmark()
      viewer.log_list:select(20)
      viewer:toggle_bookmark()
      local entry = viewer:view_source().line(5)
      t.eq(type(entry), "table")
      t.contains(entry.segments[1].text, "★")
      viewer.log_list:select(1)
      t.ok(viewer:next_bookmark())
      t.eq(viewer.log_list.selected, 5)
      t.ok(viewer:next_bookmark())
      t.eq(viewer.log_list.selected, 20)
      t.ok(viewer:next_bookmark()) -- wraps
      t.eq(viewer.log_list.selected, 5)
    end)
    os.remove(path)
  end)

  t.it("exports exactly the filtered view", function()
    local path = fixture(temp_path(), 100)
    local out = temp_path()
    with_viewer({ file = path }, function(viewer)
      viewer.filter_input:set_value("ERROR")
      viewer:apply_filter()
      drain(viewer)
      local expected = viewer:view_count()
      viewer:start_export(out)
      drain(viewer)
      t.eq(viewer.export, nil)
      local file = assert(io.open(out, "rb"))
      local content = file:read("*a")
      file:close()
      local lines = 0
      for line in content:gmatch("[^\n]+") do
        lines = lines + 1
        t.contains(line, "ERROR")
      end
      t.eq(lines, expected)
    end)
    os.remove(path)
    os.remove(out)
  end)

  t.it("cancels an export when the file is reset", function()
    local path = fixture(temp_path(), 5000)
    local out = temp_path()
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      viewer:start_export(out)
      viewer:tick() -- a few lines written
      fixture(path, 10) -- rotate/truncate underneath
      viewer:tick()
      t.eq(viewer.export, nil)
      t.eq(io.open(out, "rb"), nil) -- the partial file was removed
    end)
    os.remove(path)
  end)

  t.it("follows appends and pauses on demand", function()
    local path = fixture(temp_path(), 10)
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      t.eq(viewer:view_count(), 10)
      local file = assert(io.open(path, "ab"))
      file:write("INFO appended\n")
      file:close()
      viewer:tick()
      t.eq(viewer:view_count(), 11)
      viewer:toggle_follow()
      t.eq(viewer.follow, false)
      file = assert(io.open(path, "ab"))
      file:write("INFO while paused\n")
      file:close()
      viewer:tick()
      t.eq(viewer:view_count(), 11) -- paused: nothing read
      viewer:toggle_follow()
      viewer:tick()
      t.eq(viewer:view_count(), 12)
    end)
    os.remove(path)
  end)

  t.it("detects rotation while paused", function()
    local path = fixture(temp_path(), 100)
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      viewer:toggle_follow() -- paused
      local file = assert(io.open(path, "wb"))
      file:write("ERROR new file\nERROR second\n")
      file:close()
      viewer:tick()
      t.eq(viewer:view_count(), 2)
      t.eq(viewer.log_list.selected, 1)
    end)
    os.remove(path)
  end)

  t.it("parses and compacts JSON Lines", function()
    local path = temp_path()
    local file = assert(io.open(path, "wb"))
    file:write('{"time":"t1","level":"error","message":"boom"}\n')
    file:write('{"level":"info","msg":"ok"}\n')
    file:close()
    with_viewer({ file = path }, function(viewer)
      drain(viewer)
      viewer:cycle_json() -- parse
      viewer:cycle_json() -- and compact
      local source = viewer:view_source()
      t.eq(source.line(1), "t1 ERROR boom")
      t.eq(source.line(2), "INFO ok")
    end)
    os.remove(path)
  end)

  t.it("never lets log content emit terminal control sequences", function()
    local path = temp_path()
    local file = assert(io.open(path, "wb"))
    file:write("evil \27[31mred\27[0m and \27]0;title\7 end\n")
    file:write("normal line\n")
    file:close()
    with_viewer({ file = path }, function(viewer, app)
      drain(viewer)
      viewer.search_text = "evil"
      local text = frame(app)
      t.not_contains(text, "\27")
      t.contains(text, "·[31mred")
      t.contains(text, "·]0;title·")
      -- the app keeps the original text as data; the widget sanitizes at draw
      local entry = viewer:view_source().line(1)
      t.eq(type(entry), "table")
      t.contains(entry.text, "\27[31m")
    end)
    os.remove(path)
  end)

  t.it("survives a tiny terminal", function()
    local path = fixture(temp_path(), 100)
    with_viewer({ file = path, width = 30, height = 8 }, function(viewer, app)
      drain(viewer)
      local ok, text = pcall(frame, app)
      t.ok(ok, "drawing at 30x8 failed: " .. tostring(text))
    end)
    os.remove(path)
  end)

  t.it("disposes cleanly during an active export", function()
    local path = fixture(temp_path(), 5000)
    local out = temp_path()
    local viewer = make{ file = path }
    drain(viewer)
    viewer:start_export(out)
    viewer:tick()
    viewer:dispose()
    t.eq(viewer.export, nil)
    t.eq(viewer.logfile, nil)
    os.remove(path)
  end)
end)
