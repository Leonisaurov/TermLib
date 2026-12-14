-- Stress campaign for DB Explorer: a real SQLite database, the real app on a
-- headless terminal, repeated open/page/sort/filter/query/export cycles, a
-- cancelled runaway query, and memory/leak checks.
--
-- usage: lua tests/stress_dbexplorer.lua [rows] [cycles]

local script = arg and arg[0] or ""
local root = script:match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;"
  .. root .. "/tests/?.lua;"
  .. root .. "/apps/?.lua;"
  .. root .. "/apps/dbexplorer/?.lua;" .. package.path

local tui = require("termlib")
local util = require("termlib.util")
local explorer_mod = require("dbexplorer.app")

local ROWS = tonumber(arg and arg[1] or "") or 100000
local CYCLES = tonumber(arg and arg[2] or "") or 6
local PAGE = 50

local failures, checks = 0, 0
local function check(name, value, detail)
  checks = checks + 1
  if not value then
    failures = failures + 1
    print("FAIL " .. name .. (detail and (": " .. tostring(detail)) or ""))
  end
end

local function wall_ms(fn)
  local pipe = io.popen("date +%s%N")
  local t0 = tonumber(((pipe:read("*a") or ""):gsub("%s", "")))
  pipe:close()
  fn()
  pipe = io.popen("date +%s%N")
  local t1 = tonumber(((pipe:read("*a") or ""):gsub("%s", "")))
  pipe:close()
  return (t1 - t0) / 1e6
end

local function rss_kb()
  local file = io.open("/proc/self/status", "r")
  if not file then return nil end
  local value
  for line in file:lines() do
    local kb = line:match("^VmRSS:%s+(%d+)")
    if kb then value = tonumber(kb) end
  end
  file:close()
  return value
end

local function lua_heap_kb()
  collectgarbage("collect")
  return collectgarbage("count")
end

-- ---------------------------------------------------------------------------
-- fixture
-- ---------------------------------------------------------------------------

local dir = root .. "/build/stress/dbexplorer"
os.execute("mkdir -p " .. util.shell_quote(dir))
local db_path = string.format("%s/items-%d.db", dir, ROWS)
local marker = db_path .. ".ready"
if not io.open(marker, "r") then
  os.remove(db_path)
  local sql_path = db_path .. ".sql"
  local file = assert(io.open(sql_path, "wb"))
  file:write(string.format([[
PRAGMA journal_mode = OFF;
CREATE TABLE items(
  id INTEGER PRIMARY KEY, name TEXT, payload TEXT, value REAL, tag TEXT, data BLOB);
WITH RECURSIVE counter(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM counter WHERE x < %d)
  INSERT INTO items
  SELECT x, 'name ' || x, 'payload ' || x || ' ' || hex(zeroblob(20)),
         x * 1.5, 'tag' || (x %% 10), X'00FF10'
  FROM counter;
CREATE INDEX items_name ON items(name);
CREATE INDEX items_tag ON items(tag);
]], ROWS))
  file:close()
  local ok = os.execute("sqlite3 " .. util.shell_quote(db_path)
    .. " < " .. util.shell_quote(sql_path) .. " > /dev/null")
  os.remove(sql_path)
  assert(ok == true or ok == 0, "fixture creation failed")
  local ready = assert(io.open(marker, "wb")); ready:write("ok\n"); ready:close()
end

-- ---------------------------------------------------------------------------
-- app
-- ---------------------------------------------------------------------------

local terminal = tui.terminal.new{
  backend = "headless", script = {}, width = 100, height = 30,
}
local app = tui.app{ terminal = terminal }
local explorer = explorer_mod.new{ app = app, page_size = PAGE, readonly = true }
explorer:open(db_path)
explorer:wait_jobs()

local function draw()
  app:relayout()
  app:draw()
end

explorer:load_table("items")
explorer:wait_jobs()
check("total rows", explorer.current.total == ROWS, explorer.current.total)

local heap0 = lua_heap_kb()
local rss0 = rss_kb()

local started = wall_ms(function()
  for cycle = 1, CYCLES do
    -- page forward and back: every page is loaded on demand
    for page = 0, 4 do
      explorer:ensure_row(page * PAGE + 1)
      explorer:wait_jobs()
    end
    check("page boundary", explorer.current.offset == 4 * PAGE, explorer.current.offset)

    -- sort both an indexed and a plain column
    explorer:sort_by(2, "desc")
    explorer:wait_jobs()
    explorer:sort_by(3, "asc")
    explorer:wait_jobs()

    -- filter, then clear it
    explorer.filter_input:set_value("tag = 'tag3'")
    explorer:apply_filter()
    explorer:wait_jobs()
    check("filtered total", explorer.current.total == math.floor(ROWS / 10), explorer.current.total)
    explorer.filter_input:set_value("")
    explorer:apply_filter()
    explorer:wait_jobs()

    -- a query in the results tab
    explorer.sql_editor:set_text("SELECT count(*) AS n FROM items WHERE id <= 100;")
    explorer:run_editor_sql()
    explorer:wait_jobs()
    check("query rows", explorer.last_result and #explorer.last_result.rows == 1)
  end
end)
check("no job left running", #explorer.jobs.running == 0, #explorer.jobs.running)

-- the grid asks only for the cells of the viewport, never the whole page
local view = explorer.current
explorer:sort_by(1, "asc")
explorer:wait_jobs()
local real_cell = explorer.grid.source.cell
local calls = 0
explorer.grid.source.cell = function(row, col)
  calls = calls + 1
  return real_cell(row, col)
end
draw()
explorer.grid.source.cell = real_cell
local columns = #view.columns
check("viewport-only cell requests",
  calls <= (explorer.grid.h + 1) * columns and calls < PAGE * columns,
  string.format("%d calls, %d visible rows, %d columns, page %d",
    calls, explorer.grid.h, columns, PAGE))

-- rows outside the loaded page are placeholders, not silent reads
check("outside page is a placeholder", explorer.grid.source.cell(PAGE + 5, 1) == "…")
check("inside page is data", explorer.grid.source.cell(1, 1) == "1")

-- a runaway query is cancelled in bounded time and the pool drains
explorer.sql_editor:set_text("SELECT count(*) FROM items a, items b, items c;")
explorer:run_editor_sql()
for _ = 1, 5 do explorer.jobs:poll(); tui.async.sleep(0.02) end
check("runaway query started", #explorer.jobs.running >= 1)
local cancel_started = wall_ms(function()
  explorer:cancel()
  local deadline = os.time() + 20
  while #explorer.jobs.running > 0 and os.time() < deadline do
    explorer.jobs:poll()
    tui.async.sleep(0.02)
  end
end)
check("cancel stopped the query", #explorer.jobs.running == 0, #explorer.jobs.running)
check("cancel was bounded", cancel_started < 10000, string.format("%.0f ms", cancel_started))

-- repeated open/close does not leak jobs or file handles
for _ = 1, 3 do
  explorer:open(db_path)
  explorer:wait_jobs()
  explorer:load_table("items")
  explorer:wait_jobs()
end
check("no job after reopen", #explorer.jobs.running == 0, #explorer.jobs.running)

-- export the filtered view and verify the file
local export_path = dir .. "/stress-export.csv"
explorer.filter_input:set_value("tag = 'tag3'")
explorer:apply_filter()
explorer:wait_jobs()
local expected = explorer.current.total
explorer:export{ format = "csv", path = export_path, scope = "all" }
explorer:wait_jobs()
local exported, lines = 0, 0
local handle = io.open(export_path, "rb")
if handle then
  for line in handle:lines() do
    lines = lines + 1
    if line:find("tag3", 1, true) then exported = exported + 1 end
  end
  handle:close()
end
check("export line count", lines == expected, lines .. " vs " .. tostring(expected))
check("export content", exported == expected, exported .. " tagged of " .. lines)
os.remove(export_path)
explorer.filter_input:set_value("")
explorer:apply_filter()
explorer:wait_jobs()

-- memory: the Lua heap must not follow the database or the cycle count
local heap1 = lua_heap_kb()
local rss1 = rss_kb()
check("lua heap stayed bounded", heap1 - heap0 < 4096,
  string.format("%.0f KB -> %.0f KB", heap0, heap1))
explorer:dispose()

print(string.format(
  "stress dbexplorer: %d checks, %d failed · %d rows · %d cycles in %.0f ms"
    .. " · lua heap %.0f -> %.0f KB · rss %s -> %s KB",
  checks, failures, ROWS, CYCLES, started,
  heap0, heap1,
  tostring(rss0), tostring(rss1)))
if failures > 0 then os.exit(1) end
