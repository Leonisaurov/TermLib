-- Log Viewer data layer: sparse indexing, on-demand lines, append/truncate/
-- rotation detection, level parsing and the bounded scanner.
local t = require("harness")
local logmod = require("logviewer.logfile")
local scannermod = require("logviewer.scanner")

local LEVELS = { "INFO", "DEBUG", "WARN", "ERROR", "TRACE" }

-- Deterministic fixture: `count` lines, no trailing newline on the last one.
local function write_log(path, count, start_index)
  local file = assert(io.open(path, "wb"))
  for i = start_index or 1, count do
    local level = LEVELS[(i % 5) + 1]
    file:write(string.format("%s line %d ünïcode\ttab", level, i))
    if i % 50 == 0 then file:write(" ", ("x"):rep(120)) end
    if i < count then file:write("\n") end
  end
  file:close()
end

local function temp_log()
  local path = os.tmpname()
  os.remove(path)
  return path
end

local function index_all(logfile, budget)
  repeat
    local read = logfile:refresh(budget or 65536, true)
    if read == 0 then break end
  until false
end

local function expected_line(i)
  local text = string.format("%s line %d ünïcode\ttab", LEVELS[(i % 5) + 1], i)
  if i % 50 == 0 then text = text .. " " .. ("x"):rep(120) end
  return text
end

t.describe("logviewer.logfile", function()
  t.it("indexes complete lines and keeps the partial tail", function()
    local path = temp_log()
    write_log(path, 100)
    local logfile = logmod.open(path)
    index_all(logfile)
    -- The fixture's ground truth is expected_line(): line 100 is the
    -- incomplete tail (it also carries the 120-column suffix).
    t.eq(logfile:line_count(), 99)
    t.eq(logfile.partial, expected_line(100))
    t.eq(logfile:line(1), expected_line(1))
    t.eq(logfile:line(99), expected_line(99))
    t.eq(logfile:line(100), nil)
    logfile:close()
    os.remove(path)
  end)

  t.it("keeps the index sparse", function()
    local path = temp_log()
    write_log(path, 20000)
    local logfile = logmod.open(path)
    index_all(logfile)
    t.eq(logfile:line_count(), 19999)
    local entries = 0
    for _ in pairs(logfile.index) do entries = entries + 1 end
    t.ok(entries <= 21, "expected a sparse index, got " .. entries .. " entries")
    logfile:close()
    os.remove(path)
  end)

  t.it("reads any line on demand after a large index", function()
    local path = temp_log()
    write_log(path, 50000)
    local logfile = logmod.open(path)
    index_all(logfile)
    local checks = { 1, 2, 999, 1000, 1001, 25000, 49999, 12345, 7, 40000 }
    for _, index in ipairs(checks) do
      t.eq(logfile:line(index), expected_line(index), "line " .. index)
    end
    logfile:close()
    os.remove(path)
  end)

  t.it("detects appends and completes the partial line", function()
    local path = temp_log()
    write_log(path, 10)
    local logfile = logmod.open(path)
    index_all(logfile)
    t.eq(logfile:line_count(), 9)
    local file = assert(io.open(path, "ab"))
    file:write("\nINFO appended one\nINFO appended two")
    file:close()
    t.eq(logfile:detect(), "appended")
    index_all(logfile)
    t.eq(logfile:line_count(), 11)
    t.eq(logfile:line(10), "INFO line 10 ünïcode\ttab")
    t.eq(logfile:line(11), "INFO appended one")
    t.eq(logfile.partial, "INFO appended two")
    logfile:close()
    os.remove(path)
  end)

  t.it("detects truncation and restarts", function()
    local path = temp_log()
    write_log(path, 100)
    local logfile = logmod.open(path)
    index_all(logfile)
    write_log(path, 20)
    t.eq(logfile:detect(), "truncated")
    index_all(logfile)
    t.eq(logfile:line_count(), 19)
    t.eq(logfile:line(1), expected_line(1))
    logfile:close()
    os.remove(path)
  end)

  t.it("detects rotation (a different file at the same path)", function()
    local path = temp_log()
    write_log(path, 100)
    local logfile = logmod.open(path)
    index_all(logfile)
    local file = assert(io.open(path, "wb"))
    file:write("ERROR rotated content\nERROR second line\n")
    file:close()
    t.eq(logmod and logfile:detect(), "rotated")
    index_all(logfile)
    t.eq(logfile:line_count(), 2)
    t.eq(logfile:line(1), "ERROR rotated content")
    logfile:close()
    os.remove(path)
  end)

  t.it("reports a vanished file", function()
    local path = temp_log()
    write_log(path, 10)
    local logfile = logmod.open(path)
    os.remove(path)
    t.eq(logfile:detect(), "vanished")
    logfile:close()
  end)

  t.it("bounds an exceptionally long line without losing the next lines", function()
    local path = temp_log()
    local file = assert(io.open(path, "wb"))
    file:write(("A"):rep(logmod.MAX_LINE + 5000), "B\n", "second line\n", "third")
    file:close()
    local logfile = logmod.open(path)
    index_all(logfile)
    t.eq(logfile:line_count(), 2) -- the third line is still partial
    local first = logfile:line(1)
    t.eq(#first, logmod.MAX_LINE + #"…")
    t.eq(first:sub(#first - #"…" + 1), "…")
    t.ok(first:sub(1, 1) == "A" and not first:find("B", 1, true), "kept only the head")
    t.eq(logfile:line(2), "second line")
    t.eq(logfile.partial, "third")
    t.eq(#logfile.partial, logfile.partial_len)
    logfile:close()
    os.remove(path)
  end)

  t.it("caps the retained partial line but tracks its real length", function()
    local path = temp_log()
    local file = assert(io.open(path, "wb"))
    file:write("head\n", ("Z"):rep(logmod.MAX_LINE + 1000))
    file:close()
    local logfile = logmod.open(path)
    index_all(logfile)
    t.eq(logfile:line_count(), 1)
    t.eq(logfile.partial_len, logmod.MAX_LINE + 1000)
    t.eq(#logfile.partial, logmod.MAX_LINE)
    logfile:close()
    os.remove(path)
  end)

  t.it("keeps the line cache within its entry and byte budgets", function()
    local path = temp_log()
    local file = assert(io.open(path, "wb"))
    for i = 1, 1500 do
      file:write(string.format("line %d ", i), ("p"):rep(10000), "\n")
    end
    file:close()
    local logfile = logmod.open(path)
    index_all(logfile)
    for i = 1, 1500 do
      t.ok(logfile:line(i) ~= nil, "line " .. i)
    end
    t.ok(logfile.cache_size <= logmod.CACHE_LIMIT,
      "entries " .. logfile.cache_size)
    t.ok(logfile.cache_bytes <= logmod.CACHE_BYTES + logmod.MAX_LINE,
      "bytes " .. logfile.cache_bytes)
    t.ok(logfile.cache_bytes > 0)
    -- every line is still readable after evictions
    t.eq(logfile:line(1500):sub(1, 8), "line 150")
    logfile:close()
    os.remove(path)
  end)

  t.it("normalizes levels and detects them in plain lines", function()
    t.eq(logmod.normalize_level("WARNING"), "warn")
    t.eq(logmod.normalize_level("E"), "error")
    t.eq(logmod.normalize_level(5), "error")
    t.eq(logmod.normalize_level("nonsense"), nil)
    t.eq(logmod.detect_level("[ERROR] boom"), "error")
    t.eq(logmod.detect_level("2026 WARN something"), "warn")
    t.eq(logmod.detect_level("information only"), nil)
    t.eq(logmod.detect_level("level=debug"), "debug")
    t.eq(logmod.detect_level("FATAL: x"), "fatal")
    t.eq(logmod.detect_level("error and fatal"), "fatal")
  end)

  t.it("parses JSON lines and renders them compactly", function()
    local entry = logmod.parse_json('{"time":"12:00","level":"error","message":"boom","n":3}')
    t.ok(entry)
    t.eq(logmod.parse_json("not json"), nil)
    t.eq(logmod.parse_json("plain text"), nil)
    t.eq(logmod.line_level('{"lvl":5,"msg":"x"}', true), "error")
    t.eq(logmod.line_level('{"lvl":5,"msg":"x"}', false), nil)
    t.eq(logmod.format_json('{"timestamp":"t1","severity":"info","msg":"hello"}'),
      "t1 INFO hello")
    t.eq(logmod.format_json("plain"), "plain")
  end)
end)

t.describe("logviewer.scanner", function()
  local function fixture(count)
    local path = temp_log()
    write_log(path, count)
    local logfile = logmod.open(path)
    index_all(logfile)
    return logfile, path
  end

  t.it("collects matches in bounded steps", function()
    local logfile, path = fixture(2000)
    local scanner = scannermod.new(logfile, {
      predicate = function(text) return text:find("ERROR", 1, true) ~= nil end,
    })
    local steps, scanned = 0, 0
    while not scanner:done() do
      local n = scanner:step(100)
      scanned = scanned + n
      steps = steps + 1
      t.ok(n <= 100, "a step exceeded its budget")
    end
    t.ok(steps >= 19, "expected bounded steps, got " .. steps)
    t.eq(scanned, logfile:line_count())
    t.eq(scanner:count(), 400) -- one in five
    t.eq(scanner:get(1), 3) -- line 3 is the first ERROR (LEVELS[(i % 5) + 1])
    logfile:close()
    os.remove(path)
  end)

  t.it("bounds the number of matches", function()
    local logfile, path = fixture(1000)
    local scanner = scannermod.new(logfile, {
      predicate = function() return true end,
      max_matches = 10,
    })
    while not scanner:done() do scanner:step(500) end
    t.eq(scanner:count(), 10)
    t.ok(scanner:truncated())
    logfile:close()
    os.remove(path)
  end)

  t.it("restarts when the file is reset", function()
    local logfile, path = fixture(100)
    local scanner = scannermod.new(logfile, { predicate = function() return true end })
    while not scanner:done() do scanner:step(100) end
    t.eq(scanner:count(), 99)
    local file = assert(io.open(path, "wb"))
    file:write("one\ntwo\n")
    file:close()
    index_all(logfile) -- detects the rotation and resets
    local _, done = scanner:step(100)
    t.ok(done)
    t.eq(scanner:count(), 2)
    logfile:close()
    os.remove(path)
  end)
end)
