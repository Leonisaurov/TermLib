-- Capture scenario: DB Explorer over a generated SQLite database (real app
-- code, real renderer; the headless terminal records every draw()).
local tui = require("termlib")
local util = require("termlib.util")
local explorer_mod = require("dbexplorer.app")

local path = os.tmpname()
os.remove(path)
local script = path .. ".sql"
local file = assert(io.open(script, "wb"))
file:write([[
CREATE TABLE services(
  id INTEGER PRIMARY KEY, name TEXT, region TEXT, requests INTEGER,
  latency_ms REAL, status TEXT);
WITH RECURSIVE counter(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM counter WHERE x < 500)
  INSERT INTO services
  SELECT x,
         'service-' || (x % 12),
         CASE x % 4 WHEN 0 THEN 'eu-west' WHEN 1 THEN 'us-east'
                    WHEN 2 THEN 'ap-south' ELSE 'sa-east' END,
         (x * 37) % 10000,
         (x * 13) % 250 + 0.5,
         CASE x % 7 WHEN 0 THEN 'degraded' ELSE 'healthy' END
  FROM counter;
CREATE INDEX services_name ON services(name);
]])
file:close()
local ok = os.execute("sqlite3 " .. util.shell_quote(path)
  .. " < " .. util.shell_quote(script) .. " > /dev/null")
os.remove(script)
if not (ok == true or ok == 0) then error("sqlite3 fixture failed") end

local app = tui.app()
local explorer = explorer_mod.new{ app = app, readonly = true, page_size = 50 }
explorer:open(path)
explorer:wait_jobs()
explorer:load_table("services")
explorer:wait_jobs()

local function frame()
  app:relayout()
  app:draw()
end

frame()                                                     -- table view
explorer:sort_by(5, "desc")
explorer:wait_jobs()
frame()                                                     -- sorted
explorer.filter_input:set_value("status = 'degraded'")
explorer:apply_filter()
explorer:wait_jobs()
frame()                                                     -- filtered
explorer.sql_editor:set_text(
  "SELECT region, count(*) AS n, avg(latency_ms) AS avg FROM services GROUP BY region;")
explorer:run_editor_sql()
explorer:wait_jobs()
frame()                                                     -- query result

explorer:dispose()
os.remove(path)
