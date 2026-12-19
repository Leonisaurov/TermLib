-- DB Explorer data layer: SQLite through the sqlite3 CLI (an external tool;
-- no native Lua module). Pure Lua otherwise.
--
-- Every SQL value crosses the process boundary as SQLite's own `-quote`
-- output, parsed here: text keeps embedded newlines and Unicode, blobs keep
-- their exact bytes (X'..'), NULL stays distinct and numbers keep their
-- literal form. Nothing is lossy and nothing is interpreted by the shell.
--
-- Executors:
--   * synchronous (default): io.popen, used by tests and metadata;
--   * asynchronous: the terminal app installs an executor backed by
--     termlib.async, so long queries never block the UI.
-- The callback form of every method is `done(err, result)`.

local util = require("termlib.util")
local utf8 = require("termlib.utf8")

local M = {}

-- ---------------------------------------------------------------------------
-- quoting and the wire format
-- ---------------------------------------------------------------------------

--- Quote a SQL identifier: "name" with embedded quotes doubled.
function M.identifier(name)
  return '"' .. tostring(name):gsub('"', '""') .. '"'
end

--- Quote a SQL string literal: 'value' with embedded quotes doubled.
function M.literal(value)
  return "'" .. tostring(value):gsub("'", "''") .. "'"
end

local function unhex(hex)
  if not hex or hex == "" then return "" end
  return (hex:gsub("%x%x", function(pair) return string.char(tonumber(pair, 16)) end))
end
M.unhex = unhex

--- Decode the escapes of SQLite's unistr('...') SQL literal: modern sqlite3
-- prints strings that contain control characters this way in -quote mode
-- (\uXXXX, \UXXXXXXXX, \+XXXXXX, \XXXX and \\). Unknown escapes keep the
-- escaped character, like SQLite.
local function unistr_decode(body)
  local out = {}
  local i, n = 1, #body
  while i <= n do
    local ch = body:sub(i, i)
    if ch == "\\" and i < n then
      local kind = body:sub(i + 1, i + 1)
      local length = (kind == "U" and 8) or (kind == "+" and 6) or 4
      local offset = (kind == "u" or kind == "U" or kind == "+") and 2 or 1
      local hex = body:sub(i + offset, i + offset + length - 1)
      if #hex == length and hex:match("^%x+$") then
        out[#out + 1] = utf8.encode(tonumber(hex, 16))
        i = i + offset + length
      else
        out[#out + 1] = kind
        i = i + 2
      end
    else
      out[#out + 1] = ch
      i = i + 1
    end
  end
  return table.concat(out)
end

-- Parse one SQL-quoted field at position i; returns field, next position.
local function parse_field(text, i)
  local n = #text
  local c = text:sub(i, i)
  if text:sub(i, i + 6):lower() == "unistr(" then
    local quote = i + 7
    if text:sub(quote, quote) == "'" then
      local field, after = parse_field(text, quote)
      if text:sub(after, after) == ")" then
        return { type = "text", value = unistr_decode(field.value) }, after + 1
      end
    end
  end
  if c == "'" then
    local buf = {}
    i = i + 1
    while i <= n do
      local ch = text:sub(i, i)
      if ch == "'" then
        if text:sub(i + 1, i + 1) == "'" then
          buf[#buf + 1] = "'"
          i = i + 2
        else
          i = i + 1
          break
        end
      else
        buf[#buf + 1] = ch
        i = i + 1
      end
    end
    return { type = "text", value = table.concat(buf) }, i
  elseif c == "X" or c == "x" then
    local hex = text:match("^[Xx]'([0-9A-Fa-f]*)'", i)
    if hex then
      local value = unhex(hex)
      return { type = "blob", value = value, size = #value }, i + 3 + #hex
    end
  elseif text:sub(i, i + 3) == "NULL" then
    return { type = "null", value = nil }, i + 4
  end
  -- number (or an unexpected bare token): read to the separator
  local start = i
  while i <= n and text:sub(i, i) ~= "," and text:sub(i, i) ~= "\n" and text:sub(i, i) ~= "\r" do
    i = i + 1
  end
  local raw = text:sub(start, i - 1):gsub("%s+$", "")
  return { type = "number", value = tonumber(raw), text = raw }, i
end

--- Parse `sqlite3 -quote -header` output into header names and rows.
-- Each field is { type = "text"|"blob"|"null"|"number", value = ..., text = ... }.
-- With `header = false` every record is a data row (no names are known).
function M.parse_records(text, header)
  local records = {}
  local i, n = 1, #text
  while i <= n do
    while i <= n and (text:sub(i, i) == "\n" or text:sub(i, i) == "\r") do i = i + 1 end
    if i > n then break end
    local fields = {}
    while i <= n do
      local field
      field, i = parse_field(text, i)
      fields[#fields + 1] = field
      local sep = text:sub(i, i)
      if sep == "," then
        i = i + 1
      else
        break
      end
    end
    records[#records + 1] = fields
  end
  if header == false then return nil, records end
  local columns = {}
  local first = records[1]
  if first then
    for index, field in ipairs(first) do columns[index] = M.field_text(field) end
    table.remove(records, 1)
  end
  return columns, records
end

--- Human-readable text for one field (single line).
function M.field_text(field)
  if not field or field.type == "null" then return "NULL" end
  if field.type == "blob" then
    local value = field.value or ""
    local hex = (value:gsub(".", function(ch) return string.format("%02X", ch:byte()) end))
    return string.format("BLOB[%d] %s", #value, hex:sub(1, 48) .. (#hex > 48 and "…" or ""))
  end
  if field.type == "number" then return field.text or tostring(field.value) end
  return tostring(field.value)
end

-- ---------------------------------------------------------------------------
-- Db
-- ---------------------------------------------------------------------------

local Db = {}
Db.__index = Db
M.Db = Db

local EXIT_MARKER = "__luamake_exit__:"

--- Default synchronous executor: io.popen, stderr folded into the output and
-- a non-zero exit reported as an error. The exit code is read from an appended
-- marker: Lua 5.1/LuaJIT's pipe close returns true even when the command
-- failed, so its return value cannot be trusted.
local function sync_executor(command, done)
  local pipe = io.popen("{ " .. command .. " ; } 2>&1; printf '\\n" .. EXIT_MARKER .. "%d' $?")
  if not pipe then
    done(1, "", "cannot start the command")
    return
  end
  local output = pipe:read("*a") or ""
  pipe:close()
  -- the last marker line belongs to us, whatever the command printed
  local position, init = nil, 1
  while true do
    local found = output:find("\n" .. EXIT_MARKER, init, true)
    if not found then break end
    position, init = found, found + 1
  end
  local code = 1
  if position then
    code = tonumber(output:sub(position + 1 + #EXIT_MARKER)) or 1
    output = output:sub(1, position - 1)
  end
  if code == 0 then
    done(0, output, "")
  else
    done(code, output, output)
  end
end

--- Create a database handle.
-- opts: path, readonly (default true), executor, sqlite (CLI name).
function M.new(opts)
  opts = opts or {}
  return setmetatable({
    path = opts.path,
    readonly = opts.readonly ~= false,
    executor = opts.executor or sync_executor,
    sqlite = opts.sqlite or "sqlite3",
    sql_available = nil,
    current = nil,
  }, Db)
end

--- The sqlite3 CLI exists on PATH (cached).
function Db:available()
  if self.sql_available == nil then
    local out = util.exec_capture("command -v " .. util.shell_quote(self.sqlite) .. " 2>/dev/null")
    self.sql_available = out ~= nil and out ~= ""
  end
  return self.sql_available
end

--- CLI flags shared by every invocation. Read-only is enforced by SQLite
-- itself (-readonly opens the file read-only), not by this app's parsing.
function Db:flags(opts)
  opts = opts or {}
  local flags = "-batch"
  if opts.header then flags = flags .. " -header -quote" end
  if self.readonly then flags = flags .. " -readonly" end
  return flags
end

--- Full shell command for one SQL script against this database.
function Db:command(sql)
  return string.format("%s %s %s %s",
    util.shell_quote(self.sqlite), self:flags{ header = true },
    util.shell_quote(self.path), util.shell_quote(sql))
end

--- Run a SQL script. done(code, stdout, stderr).
function Db:exec(sql, done)
  if not self:available() then
    done(127, "", "sqlite3 CLI not found (install sqlite3 or set PATH)")
    return nil
  end
  return self.executor(self:command(sql), done)
end

local function error_message(code, stdout, stderr)
  local text = (stderr ~= "" and stderr) or stdout or ""
  text = text:gsub("%s+$", "")
  if text == "" then text = "sqlite3 exited with code " .. tostring(code) end
  return text
end

--- Run a query and parse rows: done(err, { columns, rows, output }).
function Db:query(sql, done)
  return self:exec(sql, function(code, stdout, stderr)
    if code ~= 0 then
      done(error_message(code, stdout, stderr), { output = stdout })
      return
    end
    local columns, rows = M.parse_records(stdout)
    done(nil, { columns = columns or {}, rows = rows, output = stdout })
  end)
end

--- Execute a script that may not return rows: done(err, { output, changes }).
-- A `changes()` probe is appended so DML reports how many rows it touched.
function Db:execute(sql, done)
  local probe = sql .. "\n;\nSELECT 'termlib-changes=' || changes();"
  return self:exec(probe, function(code, stdout, stderr)
    if code ~= 0 then
      done(error_message(code, stdout, stderr), { output = stdout })
      return
    end
    local changes = tonumber(stdout:match("termlib%-changes=(%-?%d+)"))
    local rest = stdout:gsub("termlib%-changes=%-?%d+\r?\n?", "")
    done(nil, { output = rest, changes = changes })
  end)
end

--- True when the SQL text returns rows (SELECT/WITH/PRAGMA/EXPLAIN/VALUES).
function M.returns_rows(sql)
  local trimmed = sql:gsub("^%s+", "")
  local word = trimmed:match("^(%a+)") or ""
  word = word:lower()
  return word == "select" or word == "with" or word == "pragma"
    or word == "explain" or word == "values"
end

--- Split a SQL script on semicolons outside strings and comments.
-- Conservative by design: a construct it cannot see through stays inside one
-- statement, so a write is never hidden in a "read-only" prefix.
function M.split_statements(sql)
  local statements = {}
  local start, i, n = 1, 1, #sql
  while i <= n do
    local ch = sql:sub(i, i)
    if ch == "'" or ch == '"' or ch == "`" then
      local quote = ch
      i = i + 1
      while i <= n do
        local c = sql:sub(i, i)
        if c == quote then
          if sql:sub(i + 1, i + 1) == quote then
            i = i + 2
          else
            i = i + 1
            break
          end
        else
          i = i + 1
        end
      end
    elseif ch == "[" then
      local close = sql:find("]", i + 1, true)
      i = close and close + 1 or n + 1
    elseif ch == "-" and sql:sub(i + 1, i + 1) == "-" then
      local newline = sql:find("\n", i + 2, true)
      i = newline and newline + 1 or n + 1
    elseif ch == "/" and sql:sub(i + 1, i + 1) == "*" then
      local close = sql:find("*/", i + 2, true)
      i = close and close + 2 or n + 1
    elseif ch == ";" then
      local statement = sql:sub(start, i - 1)
      if statement:find("%S") then statements[#statements + 1] = statement end
      i = i + 1
      start = i
    else
      i = i + 1
    end
  end
  local rest = sql:sub(start)
  if rest:find("%S") then statements[#statements + 1] = rest end
  return statements
end

-- Pragmas that only read metadata. A pragma with an argument ("=") is never
-- assumed read-only, even for these names.
local READONLY_PRAGMAS = {
  table_info = true, table_xinfo = true, table_list = true,
  index_list = true, index_info = true, index_xinfo = true,
  foreign_key_list = true, foreign_key_check = true, database_list = true,
  collation_list = true, compile_options = true, function_list = true,
  module_list = true, pragma_list = true, integrity_check = true,
  quick_check = true, page_count = true, freelist_count = true,
  encoding = true, journal_mode = true, user_version = true, schema_version = true,
}

--- True when one statement is known not to modify the database.
-- Anything unrecognized (WITH included: it may wrap a write) is "not known
-- read-only"; SQLite's -readonly remains the enforcement in read-only mode.
function M.readonly_statement(sql)
  local word = (sql:gsub("^%s+", ""):match("^(%a+)")) or ""
  word = word:lower()
  if word == "select" or word == "explain" or word == "values" then return true end
  if word == "pragma" then
    local name = sql:match("[Pp][Rr][Aa][Gg][Mm][Aa]%s+([%w_]+)")
    if not name or sql:find("=", 1, true) then return false end
    return READONLY_PRAGMAS[name:lower()] == true
  end
  return false
end

--- True when every statement of the script is known read-only.
function M.readonly_script(sql)
  local statements = M.split_statements(sql)
  if #statements == 0 then return true end
  for _, statement in ipairs(statements) do
    if not M.readonly_statement(statement) then return false end
  end
  return true
end

--- Open (validate) the database file: done(err, { tables, views }).
function Db:open(done)
  if not self.path then done("no database path") return end
  local f = io.open(self.path, "rb")
  if not f then done("cannot read " .. self.path) return end
  f:close()
  return self:query(
    "SELECT count(*) AS n FROM sqlite_master;", function(err, result)
      if err then done(err) return end
      done(nil, { objects = tonumber(result.rows[1] and result.rows[1][1].value) or 0 })
    end)
end

--- Tables and views: done(err, { tables = {..}, views = {..} }).
function Db:objects(done)
  return self:query(
    "SELECT type, name FROM sqlite_master WHERE type IN ('table','view')"
      .. " AND name NOT LIKE 'sqlite_%' ORDER BY type, name;",
    function(err, result)
      if err then done(err) return end
      local out = { tables = {}, views = {} }
      for _, row in ipairs(result.rows) do
        local kind, name = row[1].value, row[2].value
        if kind == "table" then out.tables[#out.tables + 1] = name
        elseif kind == "view" then out.views[#out.views + 1] = name end
      end
      done(nil, out)
    end)
end

--- Column metadata: done(err, { { name, type, notnull, pk, default }, ... }).
function Db:table_info(name, done)
  return self:query("SELECT * FROM pragma_table_info(" .. M.literal(name) .. ");",
    function(err, result)
      if err then done(err) return end
      local columns = {}
      for _, row in ipairs(result.rows) do
        columns[#columns + 1] = {
          name = row[2].value,
          type = row[3].value,
          notnull = tonumber(row[4].value) or 0,
          default = row[5].type == "null" and nil or row[5].value,
          pk = tonumber(row[6].value) or 0,
        }
      end
      done(nil, columns)
    end)
end

--- Schema text and indexes: done(err, { sql, indexes = { {name, unique}, .. } }).
function Db:schema(name, done)
  return self:query(
    "SELECT sql FROM sqlite_master WHERE name = " .. M.literal(name) .. " AND type IN ('table','view');",
    function(err, result)
      if err then done(err) return end
      local sql = result.rows[1] and result.rows[1][1].value or nil
      self:query("SELECT name, \"unique\" FROM pragma_index_list(" .. M.literal(name) .. ");",
        function(err2, indexes)
          if err2 then done(err2) return end
          local list = {}
          for _, row in ipairs(indexes.rows) do
            list[#list + 1] = { name = row[1].value, unique = tonumber(row[2].value) == 1 }
          end
          done(nil, { sql = sql, indexes = list })
        end)
    end)
end

--- Rows of one table page.
-- opts: where (raw SQL), order_by, direction ("asc"/"desc"), limit, offset.
-- done(err, { columns, rows, offset, limit })
function Db:page(name, opts, done)
  opts = opts or {}
  local sql = "SELECT * FROM " .. M.identifier(name)
  if opts.where and opts.where ~= "" then sql = sql .. " WHERE " .. opts.where end
  if opts.order_by and opts.order_by ~= "" then
    local direction = opts.direction == "desc" and "DESC" or "ASC"
    sql = sql .. " ORDER BY " .. M.identifier(opts.order_by) .. " " .. direction .. " NULLS LAST"
  end
  local limit = math.max(1, opts.limit or 100)
  local offset = math.max(0, opts.offset or 0)
  sql = sql .. " LIMIT " .. limit .. " OFFSET " .. offset .. ";"
  return self:query(sql, function(err, result)
    if err then done(err) return end
    done(nil, {
      columns = result.columns, rows = result.rows,
      offset = offset, limit = limit, sql = sql,
    })
  end)
end

--- Row count with the same filter as a page.
function Db:count(name, where, done)
  local sql = "SELECT count(*) AS n FROM " .. M.identifier(name)
  if where and where ~= "" then sql = sql .. " WHERE " .. where end
  return self:query(sql .. ";", function(err, result)
    if err then done(err) return end
    local n = result.rows[1] and tonumber(result.rows[1][1].value) or 0
    done(nil, n)
  end)
end

--- Write a query result to a file.
-- format: "csv" (streamed by sqlite3), "tsv" (streamed), or
-- "json"/"markdown"/"sql" built from the quoted result in memory.
-- done(err, { path, rows })
function Db:export(sql, format, path, done)
  path = path or "export.txt"
  if format == "csv" or format == "tsv" then
    local flags = format == "csv" and "-csv"
      or ("-separator " .. util.shell_quote("\t"))
    -- Same read-only enforcement as every other invocation: an export must
    -- never become a write channel for a multi-statement script.
    local command = string.format("%s %s %s %s %s > %s",
      util.shell_quote(self.sqlite), self:flags(), flags,
      util.shell_quote(self.path), util.shell_quote(sql),
      util.shell_quote(path))
    return self.executor(command, function(code, stdout, stderr)
      if code ~= 0 then done(error_message(code, stdout, stderr)) return end
      done(nil, { path = path, format = format })
    end)
  end
  return self:query(sql, function(err, result)
    if err then done(err) return end
    local lines = {}
    if format == "json" then
      -- Built field by field so the exact SQLite literal survives: 64-bit
      -- integers must not round-trip through a Lua float, BLOBs become
      -- X'hex' (like the SQL export) instead of raw bytes, NULL becomes null.
      local json = require("termlib.json")
      local records = {}
      for _, row in ipairs(result.rows) do
        local parts = {}
        for i, name in ipairs(result.columns) do
          local field = row[i]
          local encoded
          if field.type == "null" then
            encoded = "null"
          elseif field.type == "number" then
            local raw = field.text or tostring(field.value)
            if raw:match("^%-?%d+%.?%d*[eE]?[%+%-]?%d*$") then
              encoded = raw -- already a JSON number literal
            else
              encoded = json.encode(raw) -- Inf/NaN and other odd tokens
            end
          elseif field.type == "blob" then
            encoded = json.encode("X'" .. (field.value:gsub(".",
              function(ch) return string.format("%02x", ch:byte()) end)) .. "'")
          else
            encoded = json.encode(field.value)
          end
          parts[#parts + 1] = json.encode(name) .. ":" .. encoded
        end
        records[#records + 1] = "{" .. table.concat(parts, ",") .. "}"
      end
      lines[1] = "[" .. table.concat(records, ",") .. "]"
    elseif format == "markdown" then
      lines[#lines + 1] = "| " .. table.concat(result.columns, " | ") .. " |"
      local separators = {}
      for _ = 1, #result.columns do separators[#separators + 1] = "---" end
      lines[#lines + 1] = "| " .. table.concat(separators, " | ") .. " |"
      for _, row in ipairs(result.rows) do
        local cells = {}
        for i = 1, #result.columns do
          cells[i] = (M.field_text(row[i]):gsub("|", "\\|"))
        end
        lines[#lines + 1] = "| " .. table.concat(cells, " | ") .. " |"
      end
    else -- sql
      for _, row in ipairs(result.rows) do
        local values = {}
        for i = 1, #result.columns do
          local field = row[i]
          if field.type == "null" then values[i] = "NULL"
          elseif field.type == "blob" then
            values[i] = "X'" .. (field.value:gsub(".", function(ch) return string.format("%02x", ch:byte()) end)) .. "'"
          elseif field.type == "number" then values[i] = field.text
          else values[i] = M.literal(field.value) end
        end
        lines[#lines + 1] = "INSERT INTO result VALUES (" .. table.concat(values, ", ") .. ");"
      end
    end
    local file = io.open(path, "wb")
    if not file then done("cannot write " .. path) return end
    file:write(table.concat(lines, "\n"), "\n")
    file:close()
    done(nil, { path = path, format = format, rows = #result.rows })
  end)
end

--- Cancel the job of the async executor, when there is one.
function Db:cancel()
  if self.current and self.current.cancel then self.current:cancel() end
end

return M
