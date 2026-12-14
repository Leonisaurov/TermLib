-- DB Explorer: a TermLib application to explore SQLite databases through the
-- sqlite3 CLI. Only public TermLib APIs are used (require("termlib")).
--
--   lua main.lua [database.sqlite]
--
-- Keys: Ctrl-O open · Ctrl-R read-only · Ctrl-F filter · Ctrl-Enter run SQL
--       Ctrl-X cancel · Ctrl-E export · Ctrl-H history · F2 schema · F5 reload

local tui = require("termlib")
local dbmod = require("dbexplorer.db")

local M = {}

local App = {}
App.__index = App
M.App = App

local function field_text(field)
  return dbmod.field_text(field)
end

-- Paths, table names and error text are untrusted: never emit control
-- sequences from them.
local sanitize = tui.unicode.sanitize

local function now_ms(app)
  return app.timers and app.timers.now or (os.time() * 1000)
end

-- ---------------------------------------------------------------------------
-- construction
-- ---------------------------------------------------------------------------

--- Create the explorer. opts.app (a TermLib app) and opts.executor can be
-- injected; opts.db opens a database immediately; opts.readonly (default
-- true) opens SQLite itself in read-only mode.
function M.new(opts)
  opts = opts or {}
  local self = setmetatable({}, App)
  self.app = opts.app or tui.app{ mouse = true }
  self.readonly = opts.readonly ~= false
  self.page_size = opts.page_size or 100
  self.max_messages = opts.max_messages or 200
  self.history = {}
  self.messages = {}
  self.columns_cache = {}
  self.object_nodes = {}
  self.generation = 0
  self.current = nil
  self.db_path = nil
  self.jobs = tui.async.new{ app = self.app, max_jobs = 16, max_output_bytes = 16 * 1024 * 1024 }
  self.jobs_owned = true
  self:_build_ui()
  self:_bind_commands()
  if opts.db then self:open(opts.db) end
  return self
end

function App:_build_ui()
  self.header_title = tui.label{ text = " DB Explorer ", style = "bold cyan" }
  self.db_label = tui.label{ text = "(no database)", flex = 1 }
  self.mode_label = tui.label{ text = "RO", style = "bold yellow" }
  self.header = tui.box{ direction = "row", height = 1 }
  self.header:add(self.header_title)
  self.header:add(self.db_label)
  self.header:add(self.mode_label)

  self.filter_input = tui.input{ placeholder = "WHERE expression (Ctrl-F), Enter applies" }
  self.filter_input.on_submit = function() self:apply_filter() end
  self.sort_label = tui.label{ text = "", text_align = "right", width = 24 }
  self.toolbar = tui.box{ direction = "row", height = 1, gap = 1 }
  self.toolbar:add(tui.label{ text = " Filter: " })
  self.toolbar:add(self.filter_input)
  self.toolbar:add(self.sort_label)

  -- data grid
  self.grid = tui.datagrid{
    columns = {},
    source = { count = function() return 0 end, cell = function() return "" end },
    row_numbers = true,
    empty_text = "no table selected",
    on_change = function(row) self:ensure_row(row) end,
    on_select = function(row, col) self:inspect_row(row, col) end,
    on_sort = function(column, direction) self:sort_by(column, direction) end,
  }

  -- SQL editor and results
  self.sql_editor = tui.editor{ show_numbers = true, wrap = false, text = "" }
  self.results_grid = tui.datagrid{
    columns = {},
    source = { count = function() return 0 end, cell = function() return "" end },
    row_numbers = true,
    empty_text = "no query result",
    on_select = function(row) self:inspect_result(row) end,
  }
  self.history_list = tui.list{ items = {}, on_select = function(item)
    if item and item.sql then self.sql_editor:set_text(item.sql) end
  end }

  self.schema_view = tui.editor{ readonly = true, wrap = true, text = "" }

  self.tabs = tui.tabs{
    tabs = {
      { title = "Data", content = self.grid },
      { title = "SQL", content = self.sql_editor },
      { title = "Results", content = self.results_grid },
      { title = "Schema", content = self.schema_view },
      { title = "History", content = self.history_list },
    },
  }

  self.objects_tree = tui.treeview{
    nodes = {},
    on_select = function(node) self:select_node(node) end,
  }

  self.dock = tui.dock{
    left = 30,
    bottom = 6,
    flex = 1,
    panels = {
      { id = "objects", title = "Objects", area = "left", widget = self.objects_tree },
      { id = "main", title = "Main", area = "center", widget = self.tabs },
      { id = "messages", title = "Messages", area = "bottom", widget = self.messages_list() },
    },
  }
  self.messages_widget = self.dock:panel("messages").page

  self.notifications = tui.notifications{ max_items = 2, timeout = 4000 }
  self.status = tui.label{ text = "ready" }

  self.root = tui.box{ direction = "column" }
  self.root:add(self.header)
  self.root:add(self.toolbar)
  self.root:add(self.dock)
  self.root:add(self.notifications)
  self.root:add(self.status)
  self.app:set_root(self.root)
  self.app:focus_widget(self.objects_tree)
end

function App:messages_list()
  return tui.list{ items = {}, empty_text = "no messages" }
end

function App:_bind_commands()
  local commands = tui.commands.new()
  local function bind(name, keys, description, run)
    commands:register(name, { keys = keys, description = description, run = run })
  end
  bind("open", { "ctrl+o" }, "Open a database", function() self:open_dialog() end)
  bind("quit", { "ctrl+q" }, "Quit", function() self.app:quit() end)
  bind("filter", { "ctrl+f" }, "Focus the filter", function()
    self.app:focus_widget(self.filter_input)
  end)
  bind("run", { "ctrl+enter" }, "Run the SQL editor", function() self:run_editor_sql() end)
  bind("cancel", { "ctrl+x" }, "Cancel the running query", function() self:cancel() end)
  bind("readonly", { "ctrl+r" }, "Toggle read-only mode", function() self:toggle_readonly() end)
  bind("export", { "ctrl+e" }, "Export the current result", function() self:export_dialog() end)
  bind("history", { "ctrl+h" }, "Show the query history", function()
    self:show_tab(5)
    self.app:focus_widget(self.history_list)
  end)
  bind("schema", { "f2" }, "Show the schema of the selected object", function()
    if self.current and self.current.name then
      self:show_schema(self.current.name)
      self:show_tab(4)
      self.app:focus_widget(self.schema_view)
    end
  end)
  bind("reload", { "f5" }, "Reload the current view", function() self:refresh() end)
  self.commands = commands
  self.app:set_commands(commands)
end

-- ---------------------------------------------------------------------------
-- async plumbing
-- ---------------------------------------------------------------------------

function App:next_generation()
  -- Cancel jobs left over from an older user action (a query for a page that
  -- is no longer current) before starting a new one.
  if self.jobs then
    for _, job in ipairs(self.jobs.running) do
      if job.generation and job.generation ~= self.generation then job:cancel() end
    end
  end
  self.generation = self.generation + 1
  return self.generation
end

function App:stale(generation)
  return generation ~= self.generation
end

-- Executor handed to the Db: each SQL run becomes one async job.
function App:executor()
  return function(command, done)
    local job, reason = self.jobs:run(command, {
      on_done = function(finished, code)
        done(code, finished:stdout(), finished:stderr())
      end,
    })
    if not job then
      done(1, "", "no free job slot (" .. tostring(reason) .. ")")
      return
    end
    job.generation = self.generation
    self.current_job = job
    return job
  end
end

function App:ensure_db()
  if self.db then return true end
  if self.db_path then
    self.db = dbmod.new{
      path = self.db_path,
      readonly = self.readonly,
      executor = self:executor(),
    }
    return true
  end
  return false
end

--- Poll the async jobs until none is running (tests and scripts; the real
-- app polls from a timer).
function App:wait_jobs(limit)
  limit = limit or 500
  local polls = 0
  while #self.jobs.running > 0 do
    self.jobs:poll()
    polls = polls + 1
    if polls > limit then error("jobs did not finish") end
    tui.async.sleep(0.01)
  end
end

-- ---------------------------------------------------------------------------
-- messages
-- ---------------------------------------------------------------------------

function App:log(text, level)
  level = level or "info"
  text = sanitize(text)
  local symbol = level == "error" and "✗" or level == "warning" and "!" or level == "success" and "✓" or "·"
  local line = symbol .. " " .. tostring(text)
  table.insert(self.messages, 1, line)
  while #self.messages > self.max_messages do table.remove(self.messages) end
  if self.messages_widget then self.messages_widget:set_items(self.messages) end
  if self.notifications then self.notifications:notify(text, level) end
end

function App:error(text)
  self:log(text, "error")
  if self.status then self.status:set_text("✗ " .. sanitize(text)) end
end

function App:status_text(text)
  if self.status then self.status:set_text(sanitize(text)) end
end

-- ---------------------------------------------------------------------------
-- database lifecycle
-- ---------------------------------------------------------------------------

--- Open a database file (the path is validated by SQLite itself).
function App:open(path)
  if not path or path == "" then return end
  self.db_path = path
  self.db = dbmod.new{
    path = path,
    readonly = self.readonly,
    executor = self:executor(),
  }
  self.columns_cache = {}
  self.current = nil
  self.db_label:set_text(" " .. sanitize(path) .. " ")
  self.mode_label:set_text(self.readonly and "RO" or "RW")
  self:status_text("opening " .. path)
  local generation = self:next_generation()
  self.db:open(function(err)
    if self:stale(generation) then return end
    if err then
      self:error("open: " .. err)
      return
    end
    self:log("opened " .. path, "success")
    self:refresh_objects()
  end)
end

function App:open_dialog()
  local picker = tui.filepicker{
    title = "Open database",
    start = ".",
    on_select = function(path) self:open(path) end,
  }
  picker:open(self.app)
end

function App:toggle_readonly()
  self.readonly = not self.readonly
  self.mode_label:set_text(self.readonly and "RO" or "RW")
  self:log(self.readonly and "read-only mode" or "write mode", "warning")
  if self.db_path then self:open(self.db_path) end
end

function App:refresh_objects()
  local generation = self:next_generation()
  self.db:objects(function(err, objects)
    if self:stale(generation) then return end
    if err then
      self:error("objects: " .. err)
      return
    end
    self.objects = objects
    self:rebuild_tree()
    self:status_text(string.format("%d tables, %d views",
      #objects.tables, #objects.views))
  end)
end

function App:rebuild_tree()
  local objects = self.objects or { tables = {}, views = {} }
  local function object_nodes(names, kind)
    local list = {}
    for _, name in ipairs(names) do
      local node = {
        text = name,
        kind = kind,
        name = name,
        children = function() return self:column_nodes(name) end,
      }
      self.object_nodes[name] = node
      list[#list + 1] = node
    end
    return list
  end
  local root = {
    text = self.db_path and tui.util.basename(self.db_path) or "database",
    expanded = true,
    children = {
      { text = "Tables (" .. #objects.tables .. ")", expanded = true,
        children = function() return object_nodes(objects.tables, "table") end },
      { text = "Views (" .. #objects.views .. ")", expanded = true,
        children = function() return object_nodes(objects.views, "view") end },
    },
  }
  self.objects_tree:set_nodes{ root }
  self.objects_tree.selected = 1
end

--- Column nodes for the tree: cached metadata or a placeholder that loads.
function App:column_nodes(name)
  local cached = self.columns_cache[name]
  if cached then
    local nodes = {}
    for _, column in ipairs(cached) do
      nodes[#nodes + 1] = { text = column.name .. " : " .. (column.type or "") }
    end
    return nodes
  end
  self:load_columns(name)
  return { { text = "loading…" } }
end

function App:load_columns(name, done)
  if self.columns_cache[name] then
    if done then done(self.columns_cache[name]) end
    return
  end
  self.db:table_info(name, function(err, columns)
    if err then
      self:error("columns: " .. err)
      return
    end
    self.columns_cache[name] = columns
    self.objects_tree:forget(self.object_nodes[name])
    if done then done(columns) end
  end)
end

function App:select_node(node)
  if node.kind == "table" or node.kind == "view" then
    self:load_table(node.name, node.kind)
  end
end

-- ---------------------------------------------------------------------------
-- table browsing
-- ---------------------------------------------------------------------------

function App:load_table(name, kind)
  self.current = {
    kind = kind or "table",
    name = name,
    where = self.filter_input:get_value() or "",
    order_by = nil,
    direction = "asc",
    offset = 0,
    total = nil,
    columns = {},
    rows = {},
  }
  self.sort_label:set_text("")
  self:show_tab(1)
  if self.app then self.app:focus_widget(self.grid) end
  self:load_page(0)
  self:load_columns(name)
  self:show_schema(name)
end

function App:show_tab(index)
  self.tabs:set_active(index)
end

function App:load_page(offset)
  local view = self.current
  if not view or not self:ensure_db() then return end
  view.offset = math.max(0, offset or view.offset or 0)
  local generation = self:next_generation()
  self:status_text(string.format("loading %s rows %d-%d…", view.name,
    view.offset + 1, view.offset + self.page_size))
  local function fetch_page(total)
    view.total = total
    self.db:page(view.name, {
      where = view.where, order_by = view.order_by, direction = view.direction,
      limit = self.page_size, offset = view.offset,
    }, function(err2, page)
      if self:stale(generation) then return end
      if err2 then
        self:error("page: " .. err2)
        return
      end
      view.columns = page.columns
      view.rows = page.rows
      view.sql = page.sql
      self:update_grid()
      self:status_text(string.format("%s: %d rows · showing %d-%d · %s",
        view.name, total, view.offset + 1,
        math.min(total, view.offset + #page.rows),
        view.order_by and ("sorted by " .. view.order_by .. " " .. view.direction) or "unsorted"))
    end)
  end
  -- count(*) is a full scan at a million rows: reuse it until the table or
  -- the filter changes (a write invalidates it explicitly).
  local count_key = view.name .. "\0" .. view.where
  if view.total ~= nil and view.count_key == count_key then
    fetch_page(view.total)
    return
  end
  self.db:count(view.name, view.where, function(err, total)
    if self:stale(generation) then return end
    if err then
      self:error("count: " .. err)
      return
    end
    view.count_key = count_key
    fetch_page(total)
  end)
end

function App:update_grid()
  local view = self.current
  if not view then return end
  local columns = {}
  for i, name in ipairs(view.columns) do
    columns[i] = { title = name, flex = math.max(1, math.min(4, math.floor(60 / math.max(1, #view.columns)))) }
  end
  self.grid.columns = columns
  self.grid:set_source{
    count = function() return view.total or #view.rows end,
    cell = function(row, col)
      local local_row = row - view.offset
      local entry = view.rows[local_row]
      if not entry then return "…" end
      return field_text(entry[col])
    end,
    style = function(row, col)
      local entry = view.rows[row - view.offset]
      local field = entry and entry[col]
      if field and field.type == "null" then return tui.theme.get("muted") end
      if field and field.type == "blob" then return tui.theme.get("title_accent") end
      return nil
    end,
  }
end

--- Keep the selection inside the loaded page: jump when it leaves it.
function App:ensure_row(row)
  local view = self.current
  if not view or view.total == nil then return end
  local page_start = math.floor((row - 1) / self.page_size) * self.page_size
  if page_start ~= view.offset then self:load_page(page_start) end
end

function App:sort_by(column_index, direction)
  local view = self.current
  if not view then return end
  view.order_by = view.columns[column_index]
  view.direction = direction
  view.offset = 0
  self.sort_label:set_text(view.order_by .. " " .. direction)
  self:load_page(0)
end

function App:apply_filter()
  if not self.current then return end
  self.current.where = self.filter_input:get_value() or ""
  self.current.offset = 0
  self:load_page(0)
end

function App:refresh()
  if self.current then self:load_page(self.current.offset) else self:refresh_objects() end
end

function App:show_schema(name)
  if not self:ensure_db() then return end
  self.db:schema(name, function(err, schema)
    if err then
      self:error("schema: " .. err)
      return
    end
    if self.current and self.current.name ~= name then return end -- stale
    local lines = { schema.sql or ("-- no schema for " .. name), "" }
    if #schema.indexes > 0 then
      lines[#lines + 1] = "-- indexes:"
      for _, index in ipairs(schema.indexes) do
        lines[#lines + 1] = "--   " .. index.name .. (index.unique and " (unique)" or "")
      end
    end
    self.schema_view:set_text(table.concat(lines, "\n"))
  end)
end

-- ---------------------------------------------------------------------------
-- row inspection
-- ---------------------------------------------------------------------------

function App:inspect_row(row, col)
  local view = self.current
  local entry = view and view.rows[row - view.offset]
  if not entry then return end
  local lines = {}
  for i, name in ipairs(view.columns) do
    local field = entry[i]
    local value = field_text(field)
    if field.type == "blob" then
      value = value .. "\n  hex: " .. (field.value:gsub(".", function(ch)
        return string.format("%02X ", ch:byte())
      end))
    elseif field.type == "text" and (value:find("\n", 1, true)) then
      value = "\n" .. value:gsub("\n", "\n  ")
    end
    lines[#lines + 1] = string.format("%s [%s]: %s", name, field.type, value)
  end
  local dialog
  dialog = tui.dialog{
    title = " Row " .. row .. " ",
    width = math.min(70, self.app.width > 0 and self.app.width - 4 or 76),
    height = math.min(18, #lines + 6),
    content = tui.editor{ readonly = true, wrap = true, text = table.concat(lines, "\n") },
    buttons = { { text = "Close" } },
  }
  dialog:open(self.app)
end

function App:inspect_result(row)
  local result = self.last_result
  if not result or not result.rows[row] then return end
  local lines = {}
  for i, name in ipairs(result.columns) do
    local field = result.rows[row][i]
    lines[#lines + 1] = string.format("%s [%s]: %s", name, field.type, field_text(field))
  end
  local dialog = tui.dialog{
    title = " Result row " .. row .. " ",
    width = math.min(70, self.app.width > 0 and self.app.width - 4 or 76),
    height = math.min(18, #lines + 6),
    content = tui.editor{ readonly = true, wrap = true, text = table.concat(lines, "\n") },
    buttons = { { text = "Close" } },
  }
  dialog:open(self.app)
end

-- ---------------------------------------------------------------------------
-- SQL
-- ---------------------------------------------------------------------------

function App:run_editor_sql()
  local sql = (self.sql_editor:text() or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if sql == "" then return end
  if not self:ensure_db() then
    self:error("no database open")
    return
  end
  if self.readonly then
    -- SQLite's -readonly is the enforcement; this only avoids a pointless run.
    if dbmod.returns_rows(sql) then
      self:execute_sql(sql)
    else
      self:error("read-only mode: switch with Ctrl-R to run a modifying statement")
    end
    return
  end
  -- A script is run without confirmation only when every statement is known
  -- read-only: "SELECT 1; DROP TABLE x" is a write script, whatever its first
  -- word is.
  if dbmod.readonly_script(sql) then
    self:execute_sql(sql)
    return
  end
  local count = #dbmod.split_statements(sql)
  local dialog
  dialog = tui.dialog{
    title = " Confirm ",
    message = string.format("Run %d statement%s? They can modify the database:\n\n%s",
      count, count == 1 and "" or "s", sql:sub(1, 400)),
    buttons = {
      { text = "Run", on_click = function() self:execute_sql(sql) end },
      { text = "Cancel" },
    },
  }
  dialog:open(self.app)
end

function App:execute_sql(sql)
  local generation = self:next_generation()
  local started = now_ms(self.app)
  self:status_text("running…")
  local function finish(err, result, returns)
    if self:stale(generation) then return end
    local elapsed = now_ms(self.app) - started
    table.insert(self.history, 1, {
      sql = sql:gsub("%s+", " "):sub(1, 120),
      ok = err == nil,
      text = (err and "✗ " or "✓ ") .. sql:gsub("%s+", " "):sub(1, 100),
    })
    self:update_history()
    if err then
      self:error("SQL: " .. err)
      return
    end
    if returns then
      result.sql = sql
      self.last_result = result
      self:show_result(result)
      self:log(string.format("%d rows in %d ms", #result.rows, elapsed), "success")
      self:status_text(string.format("%d rows · %d ms", #result.rows, elapsed))
    else
      self:log(string.format("statement ok, %s rows changed in %d ms",
        tostring(result.changes), elapsed), "success")
      self:status_text("statement ok · " .. tostring(result.changes) .. " rows changed")
      if self.current then
        self.current.total = nil -- the cached row count may be stale now
        self.current.count_key = nil
        if self.current.kind == "table" then self:load_page(self.current.offset) end
      end
      self:refresh_objects()
    end
  end
  if dbmod.returns_rows(sql) then
    self.db:query(sql, function(err, result) finish(err, result, true) end)
  else
    self.db:execute(sql, function(err, result) finish(err, result, false) end)
  end
end

function App:show_result(result)
  local columns = {}
  for i, name in ipairs(result.columns) do
    columns[i] = { title = name, flex = 1 }
  end
  self.results_grid.columns = columns
  self.results_grid:set_source{
    count = function() return #result.rows end,
    cell = function(row, col)
      local entry = result.rows[row]
      return entry and field_text(entry[col]) or ""
    end,
  }
  self:show_tab(3)
end

function App:update_history()
  self.history_list:set_items(self.history)
end

function App:cancel()
  if self.current_job then
    self.current_job:cancel()
    self:log("cancelling the running query", "warning")
  end
  self.db:cancel()
end

-- ---------------------------------------------------------------------------
-- export
-- ---------------------------------------------------------------------------

function App:export_dialog()
  if not self.current and not self.last_result then
    self:error("nothing to export")
    return
  end
  local format = tui.select{ options = { "csv", "tsv", "json", "markdown", "sql" } }
  local path = tui.input{ value = "export.csv" }
  local scope = tui.select{
    options = {
      { text = "current page", value = "page" },
      { text = "all rows", value = "all" },
    },
  }
  local form = tui.form{
    fields = {
      { name = "format", label = "Format", widget = format },
      { name = "path", label = "File", widget = path, required = true },
      { name = "scope", label = "Scope", widget = scope },
    },
    on_submit = function(values)
      self:export(values)
      dialog:close()
    end,
  }
  local dialog = tui.dialog{
    title = " Export ",
    width = 60,
    height = 10,
    content = form,
    buttons = {
      { text = "Export", on_click = function() form:submit() end, close = false },
      { text = "Cancel" },
    },
  }
  dialog:open(self.app)
  format.on_change = function(value)
    path:set_value("export." .. tostring(value))
  end
end

function App:export(values)
  local view = self.current
  local sql
  if values.scope == "all" and view and view.kind == "table" then
    sql = "SELECT * FROM " .. dbmod.identifier(view.name)
    if view.where and view.where ~= "" then sql = sql .. " WHERE " .. view.where end
    if view.order_by then
      sql = sql .. " ORDER BY " .. dbmod.identifier(view.order_by)
        .. " " .. (view.direction == "desc" and "DESC" or "ASC")
    end
  elseif self.last_result and self.last_result.sql then
    sql = self.last_result.sql
  elseif view then
    sql = view.sql or "SELECT 1;"
  end
  if not sql then
    self:error("nothing to export")
    return
  end
  sql = sql:gsub(";%s*$", "") .. ";"
  self:status_text("exporting to " .. values.path .. "…")
  self.db:export(sql, values.format, values.path, function(err, result)
    if err then
      self:error("export: " .. err)
      return
    end
    self:log("exported " .. (result.rows and (result.rows .. " rows ") or "") .. "to " .. result.path, "success")
    self:status_text("exported to " .. result.path)
  end)
end

-- ---------------------------------------------------------------------------
-- run
-- ---------------------------------------------------------------------------

function App:dispose()
  if self.jobs_owned then self.jobs:dispose() end
end

function App:run()
  local ok, err = pcall(function() self.app:run() end)
  self:dispose()
  if not ok then error(err) end
end

return M
