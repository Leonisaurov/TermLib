-- Reproducible SQLite fixture shared by the DB Explorer tests.
-- Created with the sqlite3 CLI (the same external tool the app uses).
local util = require("termlib.util")
local dbmod = require("dbexplorer.db")

local M = {}

local sqlite = "sqlite3"
local shared_path

function M.available()
  local out = util.exec_capture("command -v " .. sqlite .. " 2>/dev/null")
  return out ~= nil and out ~= ""
end

local function sql(path, script)
  local script_path = path .. ".sql"
  local file = assert(io.open(script_path, "wb"))
  file:write(script)
  file:close()
  local ok = os.execute(sqlite .. " " .. util.shell_quote(path) .. " < " .. util.shell_quote(script_path))
  os.remove(script_path)
  if not (ok == true or ok == 0) then error("sqlite3 fixture failed") end
end

--- Create (once per process) and return the fixture database path.
function M.shared()
  if shared_path then return shared_path end
  shared_path = os.tmpname()
  os.remove(shared_path)
  sql(shared_path, [[
CREATE TABLE items(
  id INTEGER PRIMARY KEY, name TEXT, note TEXT, price REAL, data BLOB, tag TEXT);
INSERT INTO items VALUES (1, 'alpha', 'first', 1.5, X'00FF10', 'a');
INSERT INTO items VALUES (2, '日本語', 'line1
line2', 2.25, NULL, NULL);
INSERT INTO items VALUES (3, 'quote''s', '', -3.0, X'414243', 'c');
INSERT INTO items VALUES (4, NULL, NULL, NULL, X'00', NULL);
WITH RECURSIVE n(x) AS (SELECT 5 UNION ALL SELECT x + 1 FROM n WHERE x < 1000)
  INSERT INTO items(id, name, tag) SELECT x, 'row ' || x, 'bulk' FROM n;
CREATE VIEW item_view AS SELECT id, name FROM items;
CREATE INDEX items_name ON items(name);
CREATE TABLE "weird ""name"""("col one" TEXT, "col|two" INTEGER);
INSERT INTO "weird ""name""" VALUES ('value', 42);
]])
  return shared_path
end

--- Remove the fixture files (call once at the end of the process).
function M.cleanup()
  if not shared_path then return end
  os.remove(shared_path)
  os.remove(shared_path .. "-wal")
  os.remove(shared_path .. "-shm")
  shared_path = nil
end

return M
