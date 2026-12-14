-- DB Explorer scalability benchmark on real SQLite databases.
-- Run: lua benchmarks/dbexplorer_bench.lua [rows...]      (default 1k/100k/1M)
--
-- Every number is a real measurement against the sqlite3 CLI (the app's own
-- data layer and wire format), on one machine, median-ish of a repeated batch
-- sized to at least ~150 ms of work. Wall time is measured with `date +%s%N`
-- because the work happens in child processes (os.clock would only count the
-- parent's CPU). Memory is the process RSS from /proc.
local root = (arg and arg[0] or ""):match("^(.*)[/\\]benchmarks[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;"
  .. root .. "/?.lua;"
  .. root .. "/apps/dbexplorer/?.lua;" .. package.path

local dbmod = require("dbexplorer.db")
local util = require("termlib.util")

local sizes = {}
for i = 1, #arg do sizes[#sizes + 1] = tonumber(arg[i]) end
if #sizes == 0 then sizes = { 1000, 100000, 1000000 } end

local PAGE = 100
local BENCH_DIR = root .. "/build/bench"

-- ---------------------------------------------------------------------------
-- helpers
-- ---------------------------------------------------------------------------

local function wall_ns()
  local pipe = io.popen("date +%s%N")
  local raw = pipe:read("*a") or ""
  pipe:close()
  return tonumber((raw:gsub("%s", "")))
end

local function median(samples)
  table.sort(samples)
  return samples[math.floor(#samples / 2) + 1]
end

--- Time fn() with enough repetitions for a stable number.
local function timed(fn)
  fn() -- warmup, also estimates the cost
  local one = wall_ns()
  fn()
  one = wall_ns() - one
  local reps = math.max(1, math.min(20, math.floor(150e6 / math.max(one, 1))))
  local samples = {}
  for _ = 1, 3 do
    local start = wall_ns()
    for _ = 1, reps do fn() end
    samples[#samples + 1] = (wall_ns() - start) / 1e6 / reps
  end
  return median(samples), reps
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

local function file_size(path)
  local file = io.open(path, "rb")
  if not file then return 0 end
  local size = file:seek("end") or 0
  file:close()
  return size
end

--- Synchronous executor with the same contract as the app's async one.
local function sync_executor(command, done)
  local pipe = io.popen(command .. " 2>&1")
  if not pipe then return done(1, "", "cannot start") end
  local output = pipe:read("*a") or ""
  local ok, _, code = pipe:close()
  local success = ok == true or (type(ok) == "number" and ok == 0)
  if success then done(0, output, "") else done(tonumber(code) or 1, output, output) end
end

local function sql_script(dbpath, script)
  local file = assert(io.open(dbpath .. ".sql", "wb"))
  file:write(script)
  file:close()
  local ok = os.execute("sqlite3 " .. util.shell_quote(dbpath)
    .. " < " .. util.shell_quote(dbpath .. ".sql") .. " > /dev/null")
  os.remove(dbpath .. ".sql")
  if not (ok == true or ok == 0) then error("sqlite3 fixture failed for " .. dbpath) end
end

--- Deterministic database with n rows (created once).
local function ensure_db(n)
  os.execute("mkdir -p " .. util.shell_quote(BENCH_DIR))
  local path = BENCH_DIR .. "/dbexplorer-" .. n .. ".db"
  if file_size(path) > 0 then return path end
  sql_script(path, string.format([[
PRAGMA journal_mode = OFF;
CREATE TABLE items(
  id INTEGER PRIMARY KEY,
  name TEXT,
  payload TEXT,
  value REAL,
  tag TEXT,
  data BLOB);
WITH RECURSIVE counter(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM counter WHERE x < %d)
  INSERT INTO items
  SELECT x,
         'name ' || x,
         'payload ' || x || ' ' || hex(zeroblob(20)),
         x * 1.5,
         'tag' || (x %% 10),
         X'00FF10'
  FROM counter;
CREATE INDEX items_name ON items(name);
CREATE INDEX items_tag ON items(tag);
ANALYZE;
]], n))
  return path
end

--- Run one Db method synchronously.
local unpack = table.unpack or unpack
local function call(db, method, ...)
  local result
  local args = { ... }
  args[#args + 1] = function(err, value) result = { err = err, value = value } end
  db[method](db, unpack(args))
  if not result then error(method .. " did not call back") end
  if result.err then error(method .. ": " .. tostring(result.err)) end
  return result.value
end

-- ---------------------------------------------------------------------------
-- scenarios
-- ---------------------------------------------------------------------------

local function bench_size(n)
  local path = ensure_db(n)
  local db = dbmod.new{ path = path, readonly = true, executor = sync_executor }
  local out = { rows = n, file_kb = math.floor(file_size(path) / 1024) }
  local rss_before = rss_kb()

  out.open, _ = timed(function() call(db, "open") end)
  out.objects, _ = timed(function() call(db, "objects") end)
  out.info, _ = timed(function() call(db, "table_info", "items") end)

  out.count, _ = timed(function() call(db, "count", "items", "") end)
  out.first_page, _ = timed(function()
    call(db, "count", "items", "")
    call(db, "page", "items", { limit = PAGE, offset = 0 })
  end)
  out.page_only, _ = timed(function()
    call(db, "page", "items", { limit = PAGE, offset = 0 })
  end)
  out.deep_page, _ = timed(function()
    call(db, "page", "items", { limit = PAGE, offset = math.floor(n / 2) })
  end)
  out.last_page, _ = timed(function()
    call(db, "page", "items", { limit = PAGE, offset = math.max(0, n - PAGE) })
  end)
  out.sort_indexed, _ = timed(function()
    call(db, "page", "items", { limit = PAGE, offset = 0, order_by = "name" })
  end)
  out.sort_plain, _ = timed(function()
    call(db, "page", "items", { limit = PAGE, offset = 0, order_by = "payload" })
  end)
  out.filter, _ = timed(function()
    call(db, "count", "items", "tag = 'tag3'")
    call(db, "page", "items", { limit = PAGE, offset = 0, where = "tag = 'tag3'" })
  end)
  out.point_query, _ = timed(function()
    call(db, "query", "SELECT * FROM items WHERE id = " .. math.floor(n / 2) .. ";")
  end)

  local export_path = BENCH_DIR .. "/export-" .. n .. ".csv"
  out.export_csv, _ = timed(function()
    call(db, "export", "SELECT * FROM items;", "csv", export_path)
  end)
  out.export_kb = math.floor(file_size(export_path) / 1024)

  -- browsing keeps the Lua side flat: the pages are transient tables
  collectgarbage("collect")
  local rss_open = rss_kb()
  for offset = 0, math.min(n - PAGE, PAGE * 20), PAGE do
    call(db, "page", "items", { limit = PAGE, offset = offset })
  end
  collectgarbage("collect")
  out.rss_open_kb = rss_open and (rss_open - (rss_before or rss_open))
  out.rss_browse_kb = rss_kb() and (rss_kb() - (rss_open or rss_kb()))

  return out
end

-- ---------------------------------------------------------------------------
-- report
-- ---------------------------------------------------------------------------

local rows = {}
for _, n in ipairs(sizes) do rows[#rows + 1] = bench_size(n) end

local columns = { "rows", "file_kb", "open", "objects", "info", "count",
  "first_page", "page_only", "deep_page", "last_page", "sort_indexed",
  "sort_plain", "filter", "point_query", "export_csv", "export_kb",
  "rss_open_kb", "rss_browse_kb" }

print("DB Explorer benchmark (ms per operation, sqlite3 CLI, synchronous)")
print(table.concat(columns, "\t"))
for _, row in ipairs(rows) do
  local cells = {}
  for _, key in ipairs(columns) do
    local value = row[key]
    cells[#cells + 1] = type(value) == "number" and string.format("%.2f", value) or tostring(value)
  end
  print(table.concat(cells, "\t"))
end
