-- Bounded soak campaign for the Editor widget (and document lifecycle).
--
-- Repeats real widget operations for a fixed duration and samples the Lua
-- heap (after a full collection) and the process RSS, so a leak shows up as
-- a trend instead of a single number. The duration is CPU time (os.clock)
-- and is reported exactly: a short campaign is a short campaign, not hours.
--
--   lua tests/soak.lua [seconds] [seed] [lines] [off] [csv-path]
--
-- The fourth argument `off` disables the Editor's automatic compaction, so
-- the same campaign can be compared with and without it. The optional fifth
-- argument writes every sample as CSV (seconds,operations,heap_kb,rss_kb)
-- for trend charts. Every sample is taken after a full collection; the
-- last-quarter median is reported to expose a plateau instead of a single
-- endpoint. Compaction calls made during the campaign are timed and their
-- count, p50, p99 and maximum are reported.
--
-- Exit status is 1 when the heap after the campaign is more than
-- max(2 MB, 50 %) above the first stable sample, which is a leak signal.

local root = (arg and arg[0] or ""):match("^(.*)[/\\]tests[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

-- Memory campaign, not a speed one: LuaJIT's compiled traces are retained
-- code, not document objects, and would be counted as growth.
if jit then jit.off() end

local seconds = tonumber(arg and arg[1]) or 60
local seed = tonumber(arg and arg[2]) or 1234
local line_count = tonumber(arg and arg[3]) or 2000
local auto_compact = not (arg and arg[4] == "off")
local csv_path = arg and arg[5]

local function rand(n)
  seed = (seed * 1103515245 + 12345) % 2147483648
  return seed % n
end

local function rss_kb()
  local f = io.open("/proc/self/status", "r")
  if not f then return nil end
  local value
  for line in f:lines() do
    local kb = line:match("^VmRSS:%s+(%d+)")
    if kb then value = tonumber(kb) end
  end
  f:close()
  return value
end

local lines = {}
for i = 1, line_count do
  lines[i] = string.format("%06d %s needle", i, string.rep("abcdefghij", 4))
end
local text = table.concat(lines, "\n")
lines = nil

local editor = tui.editor{ text = text, auto_compact = auto_compact }
editor:layout{ x = 1, y = 1, w = 100, h = 30 }
local screen = tui.screen.new(100, 30)

-- Time every compaction (auto or explicit) without changing its behaviour.
local compact_times = {}
local original_compact = editor.compact
editor.compact = function(self, ...)
  local started = os.clock()
  local result = original_compact(self, ...)
  compact_times[#compact_times + 1] = os.clock() - started
  return result
end

-- The campaign keeps only what the report needs: scalar aggregates, one
-- number per heap sample (for the last-quarter median) and, when requested,
-- CSV rows written as they are taken. Retaining one table per sample used to
-- add about a megabyte of harness memory to the very heap being measured.
local csv = csv_path and assert(io.open(csv_path, "w"))
if csv then csv:write("seconds,operations,heap_kb,rss_kb\n") end
local heaps = {}
local first, last
local peak_heap, peak_rss = 0, 0
local ops = 0
local started = os.clock()

local function sample()
  collectgarbage("collect")
  local t = os.clock() - started
  local heap = collectgarbage("count")
  local rss = rss_kb()
  heaps[#heaps + 1] = heap
  if not first then first = { heap = heap, rss = rss } end
  last = { heap = heap, rss = rss }
  if heap > peak_heap then peak_heap = heap end
  if (rss or 0) > peak_rss then peak_rss = rss or 0 end
  if csv then
    csv:write(string.format("%.3f,%d,%.2f,%d\n", t, ops, heap, rss or 0))
  end
end

sample()
while os.clock() - started < seconds do
  for _ = 1, 200 do
    local op = rand(8)
    if op == 1 then editor:insert("x")
    elseif op == 2 then editor:undo()
    elseif op == 3 then editor:redo()
    elseif op == 4 then editor:goto_line(rand(line_count) + 1, 1)
    elseif op == 5 then editor:search("needle")
    elseif op == 6 then
      editor:layout{ x = 1, y = 1, w = 60 + rand(40), h = 20 + rand(10) }
      editor:draw(screen)
    elseif op == 7 then
      local box = tui.box{ border = "rounded" }
      box:add(tui.label("soak " .. ops))
      box:add(tui.progress{ value = rand(100), max = 100 })
    elseif op == 8 then
      editor:select_all()
      editor:insert("y")
      editor:undo()
    end
    ops = ops + 1
  end
  sample()
end

if csv then csv:close() end

-- Median heap of the last quarter: a plateau shows up here even when the
-- endpoint is noisy.
local quarter = {}
for index = math.max(1, #heaps - math.floor(#heaps / 4) + 1), #heaps do
  quarter[#quarter + 1] = heaps[index]
end
table.sort(quarter)
local median = quarter[math.floor(#quarter / 2) + 1] or last.heap

print(string.format("soak: %.1f s real, %d operations, %d samples, %d lines, compaction %s",
  seconds, ops, #heaps, line_count, auto_compact and "on" or "off"))
print(string.format("heap MB: first %.2f last %.2f peak %.2f last-quarter median %.2f",
  first.heap / 1024, last.heap / 1024, peak_heap / 1024, median / 1024))
print(string.format("RSS MB:  first %.1f last %.1f peak %.1f", (first.rss or 0) / 1024,
  (last.rss or 0) / 1024, peak_rss / 1024))

local measure = editor.doc:measure()
local final = editor.doc:stats()
print(string.format("document: %d nodes, %d pieces, %d segments (%d B), fragmentation %.1f, current %.0f KB, history %.0f KB",
  final.nodes, final.pieces, final.segments, final.segment_bytes, final.fragmentation,
  measure.current.bytes / 1024, measure.history.bytes / 1024))

if #compact_times > 0 then
  table.sort(compact_times)
  local function pct(p) return compact_times[math.max(1, math.ceil(#compact_times * p))] end
  print(string.format("compaction ms: %d calls, p50 %.2f p99 %.2f max %.2f",
    #compact_times, pct(0.5) * 1000, pct(0.99) * 1000, compact_times[#compact_times] * 1000))
else
  print("compaction ms: 0 calls")
end

if csv_path then
  print("samples written to " .. csv_path)
end

local growth = last.heap - first.heap
local limit = math.max(2 * 1024, first.heap * 0.5)
if growth > limit then
  print(string.format("FAIL: heap grew %.2f MB (limit %.2f MB)", growth / 1024, limit / 1024))
  os.exit(1)
end
print(string.format("OK: heap growth %.2f MB after %d operations", growth / 1024, ops))
