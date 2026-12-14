-- Log Viewer data-layer benchmark: indexing, on-demand access, sequential
-- scan and bounded memory on files with millions of lines.
-- Run: lua benchmarks/logviewer_bench.lua [lines...]   (default 1M, 5M)
local root = (arg and arg[0] or ""):match("^(.*)[/\\]benchmarks[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;"
  .. root .. "/?.lua;"
  .. root .. "/apps/logviewer/?.lua;" .. package.path

local logmod = require("logviewer.logfile")
local scannermod = require("logviewer.scanner")

local sizes = {}
for i = 1, #arg do sizes[#sizes + 1] = tonumber(arg[i]) end
if #sizes == 0 then sizes = { 1000000, 5000000 } end

local BENCH_DIR = root .. "/build/bench"
local LEVELS = { "INFO", "DEBUG", "WARN", "ERROR", "TRACE" }

local function clock_ms()
  return os.clock() * 1000
end

local function heap_kb()
  collectgarbage("collect")
  return collectgarbage("count")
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

--- Deterministic log file with n lines (created once).
local function ensure_log(n)
  os.execute("mkdir -p " .. BENCH_DIR)
  local path = string.format("%s/log-%d.log", BENCH_DIR, n)
  if file_size(path) > 0 then return path end
  local file = assert(io.open(path, "wb"))
  local buffer = {}
  for i = 1, n do
    buffer[#buffer + 1] = string.format(
      "2026-01-01T00:00:%02d.%03dZ %s worker=%d job=%d path=/api/v%d took=%dms\n",
      i % 60, i % 1000, LEVELS[(i % 5) + 1], i % 32, i, i % 11, (i * 7) % 900 + 1)
    if #buffer >= 4096 then
      file:write(table.concat(buffer))
      buffer = {}
    end
  end
  file:write(table.concat(buffer))
  file:close()
  return path
end

local function bench_size(n)
  local path = ensure_log(n)
  local size = file_size(path)
  local out = { lines = n, file_mb = size / 1024 / 1024 }
  local heap0 = heap_kb()
  local rss_before = rss_kb()

  local logfile = logmod.open(path)
  local started = clock_ms()
  repeat
    local read = logfile:refresh(256 * 1024, true)
    if read == 0 then break end
  until false
  out.index_ms = clock_ms() - started
  out.index_mb_s = out.file_mb / (out.index_ms / 1000)
  out.heap_index_kb = heap_kb() - heap0
  -- RSS delta around indexing only: the fixture creation itself churns the
  -- allocator when it runs in the same process.
  out.rss_delta_kb = (rss_kb() or 0) - (rss_before or 0)
  local entries = 0
  for _ in pairs(logfile.index) do entries = entries + 1 end
  out.index_entries = entries
  out.partial_bytes = logfile.partial_len

  -- random on-demand access (seeks to the nearest checkpoint)
  math.randomseed(42)
  local total = logfile:line_count()
  started = clock_ms()
  local hits = 0
  for _ = 1, 200 do
    local index = math.random(1, total)
    if logfile:line(index) then hits = hits + 1 end
  end
  out.random_ms = (clock_ms() - started) / 200
  out.random_hits = hits

  -- sequential access through the sequential handle
  started = clock_ms()
  for i = 1, math.min(total, 200000) do
    logfile:line(i)
  end
  out.sequential_us = (clock_ms() - started) * 1000 / math.min(total, 200000)
  out.cache_entries = logfile.cache_size
  out.cache_kb = logfile.cache_bytes / 1024

  -- bounded filter scan over the whole file
  local scanner = scannermod.new(logfile, {
    predicate = function(text) return text:find("ERROR", 1, true) ~= nil end,
  })
  started = clock_ms()
  while not scanner:done() do scanner:step(5000) end
  out.scan_ms = clock_ms() - started
  out.matches = scanner:count()
  out.truncated = scanner:truncated()

  logfile:close()
  out.heap_after_kb = heap_kb() - heap0
  return out
end

local rows = {}
for _, n in ipairs(sizes) do rows[#rows + 1] = bench_size(n) end

local columns = { "lines", "file_mb", "index_ms", "index_mb_s", "index_entries",
  "heap_index_kb", "rss_delta_kb", "random_ms", "sequential_us", "cache_entries",
  "cache_kb", "scan_ms", "matches", "truncated", "heap_after_kb" }
print("Log Viewer benchmark (one machine, single run; ms unless noted)")
print(table.concat(columns, "\t"))
for _, row in ipairs(rows) do
  local cells = {}
  for _, key in ipairs(columns) do
    local value = row[key]
    if type(value) == "number" then
      cells[#cells + 1] = string.format("%.2f", value)
    else
      cells[#cells + 1] = tostring(value)
    end
  end
  print(table.concat(cells, "\t"))
end
