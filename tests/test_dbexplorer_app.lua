-- DB Explorer UI tests: the real App/widget tree on a headless terminal,
-- with the async jobs polled by the test instead of the event loop.
local t = require("harness")
local tui = require("termlib")
local util = require("termlib.util")
local explorer_mod = require("dbexplorer.app")
local fixture_db = require("db_fixture")

local function make(opts)
  opts = opts or {}
  local terminal = tui.terminal.new{
    backend = "headless", script = {}, width = opts.width or 100, height = opts.height or 30,
  }
  local app = tui.app{ terminal = terminal }
  local explorer = explorer_mod.new{
    app = app, page_size = opts.page_size or 20, readonly = opts.readonly,
  }
  return explorer, app, terminal
end

local function frame(app)
  app:relayout()
  app:draw()
  return app.last_plain or ""
end

local function with_db(opts, fn)
  if not fixture_db.available() then t.skip("sqlite3 CLI not installed") end
  local explorer, app, terminal = make(opts)
  explorer:open(fixture_db.shared())
  explorer:wait_jobs()
  local ok, err = pcall(fn, explorer, app, terminal)
  explorer:dispose()
  if not ok then error(err, 0) end
end

t.describe("dbexplorer.app", function()
  t.it("opens a database and lists its objects", function()
    with_db({}, function(explorer, app)
      t.ok(explorer.objects, "objects were not loaded")
      t.eq(#explorer.objects.tables, 2)
      t.eq(explorer.objects.views[1], "item_view")
      t.contains(explorer.db_label.text, "lua_")
      t.ok(#explorer.objects_tree.rows > 0, "the tree is empty")
      local text = frame(app)
      t.contains(text, "DB Explorer")
      t.contains(text, "item_view")
    end)
  end)

  t.it("loads a table page into the virtual grid", function()
    with_db({}, function(explorer)
      explorer:load_table("items")
      explorer:wait_jobs()
      t.eq(explorer.current.total, 1000)
      local source = explorer.grid.source
      t.eq(source.count(), 1000)
      t.eq(source.cell(1, 1), "1")
      t.eq(source.cell(1, 2), "alpha")
      t.eq(source.cell(2, 2), "日本語")
      t.eq(source.cell(2, 5), "NULL")
      t.eq(source.cell(4, 5), "BLOB[1] 00")
      t.eq(source.cell(21, 1), "…") -- outside the loaded page
    end)
  end)

  t.it("filters and sorts", function()
    with_db({ page_size = 20 }, function(explorer)
      explorer:load_table("items")
      explorer:wait_jobs()
      explorer.filter_input:set_value("tag = 'bulk'")
      explorer:apply_filter()
      explorer:wait_jobs()
      t.eq(explorer.current.total, 996)

      explorer:sort_by(1, "desc")
      explorer:wait_jobs()
      t.eq(explorer.current.rows[1][1].value, 1000)
      t.eq(explorer.sort_label.text, "id desc")
    end)
  end)

  t.it("paginates when the selection leaves the page", function()
    with_db({ page_size = 20 }, function(explorer)
      explorer:load_table("items")
      explorer:wait_jobs()
      explorer:ensure_row(100)
      explorer:wait_jobs()
      t.eq(explorer.current.offset, 80)
      t.eq(explorer.grid.source.cell(100, 1), "100")
      t.eq(explorer.grid.source.cell(99, 1), "99")
    end)
  end)

  t.it("runs SQL from the editor and shows the results", function()
    with_db({}, function(explorer)
      explorer.sql_editor:set_text("SELECT name FROM items WHERE id <= 3 ORDER BY id;")
      explorer:run_editor_sql()
      explorer:wait_jobs()
      t.eq(explorer.tabs.active, 3) -- Results
      t.ok(explorer.last_result)
      t.eq(explorer.last_result.columns[1], "name")
      t.eq(explorer.last_result.rows[2][1].value, "日本語")
      t.eq(explorer.results_grid.source.count(), 3)
      t.eq(explorer.results_grid.source.cell(1, 1), "alpha")
      t.eq(#explorer.history, 1)
    end)
  end)

  t.it("shows SQL errors instead of results", function()
    with_db({}, function(explorer)
      explorer.sql_editor:set_text("SELECT * FROM missing_table;")
      explorer:run_editor_sql()
      explorer:wait_jobs()
      local first = explorer.messages[1] or ""
      t.contains(first, "✗")
      t.contains(first:lower(), "no such table")
      t.contains(explorer.status.text, "✗")
    end)
  end)

  t.it("refuses writes in read-only mode", function()
    with_db({ readonly = true }, function(explorer)
      explorer.sql_editor:set_text("UPDATE items SET name = 'x' WHERE id = 1;")
      explorer:run_editor_sql()
      explorer:wait_jobs()
      t.eq(explorer.app:top_layer(), nil) -- no confirmation dialog
      t.contains(explorer.messages[1], "read-only")
      t.eq(explorer.history[1], nil)
    end)
  end)

  t.it("confirms and runs a destructive statement in write mode", function()
    with_db({ readonly = false }, function(explorer, app)
      explorer:load_table("items")
      explorer:wait_jobs()
      explorer.sql_editor:set_text("UPDATE items SET name = 'changed' WHERE id = 1;")
      explorer:run_editor_sql()
      t.ok(app:top_layer(), "expected a confirmation dialog")
      app:dispatch{ type = "key", key = "enter" } -- the focused button is Run
      explorer:wait_jobs()
      t.contains(explorer.messages[1], "statement ok")
      explorer:load_table("items")
      explorer:wait_jobs()
      t.eq(explorer.grid.source.cell(1, 2), "changed")
      explorer:execute_sql("UPDATE items SET name = 'alpha' WHERE id = 1;")
      explorer:wait_jobs()
    end)
  end)

  t.it("toggles read-only mode and reopens", function()
    with_db({ readonly = true }, function(explorer)
      explorer:toggle_readonly()
      explorer:wait_jobs()
      t.eq(explorer.readonly, false)
      t.eq(explorer.mode_label.text, "RW")
      t.eq(explorer.db.readonly, false)
    end)
  end)

  t.it("exports the current page", function()
    with_db({}, function(explorer)
      explorer:load_table("items")
      explorer:wait_jobs()
      local path = os.tmpname()
      os.remove(path)
      explorer:export{ format = "csv", path = path, scope = "page" }
      explorer:wait_jobs()
      local file = io.open(path, "rb")
      t.ok(file, "export file missing")
      local content = file:read("*a")
      file:close()
      t.contains(content, "alpha")
      os.remove(path)
    end)
  end)

  t.it("opens the row inspector as a dialog", function()
    with_db({}, function(explorer, app)
      explorer:load_table("items")
      explorer:wait_jobs()
      explorer:inspect_row(2) -- the unicode/multiline row
      t.ok(app:top_layer(), "expected the inspector dialog")
      app:close_all_layers()
      t.eq(app:top_layer(), nil)
    end)
  end)

  t.it("opens the schema of an object", function()
    with_db({}, function(explorer)
      explorer:show_schema("items")
      explorer:wait_jobs()
      t.contains(explorer.schema_view:text(), "CREATE TABLE items")
    end)
  end)

  t.it("renders the explorer frame", function()
    with_db({ width = 120, height = 40 }, function(explorer, app, terminal)
      explorer:load_table("items")
      explorer:wait_jobs()
      local text = frame(app)
      t.contains(text, "Objects")
      t.contains(text, "alpha")
      t.contains(text, "id")
      t.contains(text, "rows")
    end)
  end)

  t.it("survives a tiny terminal", function()
    with_db({ width = 40, height = 10 }, function(explorer, app, terminal)
      explorer:load_table("items")
      explorer:wait_jobs()
      local ok, text = pcall(frame, app, terminal)
      t.ok(ok, "drawing at 40x10 failed: " .. tostring(text))
    end)
  end)

  t.it("confirms a multi-statement script even when it starts with SELECT", function()
    with_db({ readonly = false }, function(explorer, app)
      explorer.sql_editor:set_text("SELECT 1; UPDATE items SET name = name;")
      explorer:run_editor_sql()
      t.ok(app:top_layer(), "expected a confirmation dialog")
      app:close_all_layers()
      t.eq(explorer.history[1], nil) -- nothing ran
      -- a plain query needs no confirmation
      explorer.sql_editor:set_text("SELECT count(*) FROM items;")
      explorer:run_editor_sql()
      t.eq(app:top_layer(), nil)
      explorer:wait_jobs()
      t.ok(explorer.history[1].ok)
    end)
  end)

  t.it("reuses the row count until the filter changes", function()
    with_db({ page_size = 20 }, function(explorer)
      explorer:load_table("items")
      explorer:wait_jobs()
      local real = explorer.db.count
      local calls = 0
      explorer.db.count = function(db, name, where, done)
        calls = calls + 1
        return real(db, name, where, done)
      end
      explorer:ensure_row(100)
      explorer:wait_jobs()
      t.eq(calls, 0, "count re-ran for pure navigation")
      explorer.filter_input:set_value("tag = 'bulk'")
      explorer:apply_filter()
      explorer:wait_jobs()
      t.eq(calls, 1, "count ran once for the new filter")
      explorer:ensure_row(200)
      explorer:wait_jobs()
      t.eq(calls, 1, "count was reused after the filter")
    end)
  end)

  t.it("sanitizes control characters from the database path", function()
    if not fixture_db.available() then t.skip("sqlite3 CLI not installed") end
    local evil = os.tmpname() .. "\27[31m.db"
    os.remove(evil)
    os.execute("cp " .. util.shell_quote(fixture_db.shared()) .. " " .. util.shell_quote(evil))
    local explorer, app = make({})
    explorer:open(evil)
    explorer:wait_jobs()
    t.not_contains(explorer.db_label.text, "\27")
    t.contains(explorer.db_label.text, "·[31m")
    explorer:dispose()
    os.remove(evil)
  end)
end)
