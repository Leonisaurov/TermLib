-- Editor widget benchmark through its public API (indexed storage).
-- Run: lua benchmarks/editor_bench.lua [lines...]
-- Times are CPU seconds (os.clock), median of a few repetitions on the same
-- machine and workload. Memory is the Lua heap (collectgarbage count) after
-- opening the document, plus the process peak RSS when /proc is available.

local root = (arg and arg[0] or ""):match("^(.*)[/\\]benchmarks[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

local function median(samples)
  table.sort(samples)
  return samples[math.floor(#samples / 2) + 1]
end

local function measure(iterations, fn)
  collectgarbage("collect")
  local samples = {}
  for _ = 1, iterations do
    local start = os.clock()
    fn()
    samples[#samples + 1] = os.clock() - start
  end
  return median(samples)
end

local function make_text(line_count)
  local lines = {}
  for i = 1, line_count do
    lines[i] = string.format("%06d %s", i, string.rep("abcdefghij", 5))
  end
  return table.concat(lines, "\n")
end

local function peak_rss_kb()
  local f = io.open("/proc/self/status", "r")
  if not f then return nil end
  local value
  for line in f:lines() do
    local kb = line:match("^VmHWM:%s+(%d+)")
    if kb then value = tonumber(kb) end
  end
  f:close()
  return value
end

local sizes = {}
for _, a in ipairs(arg or {}) do
  local n = tonumber(a)
  if n then sizes[#sizes + 1] = n end
end
if #sizes == 0 then sizes = { 1000, 10000, 100000, 1000000 } end

print(string.format("%-10s %10s %10s %10s %10s %10s %10s %10s %12s",
  "lines", "open", "draw", "edit+undo", "search", "scroll", "save", "heap MB", "peak RSS MB"))

for _, line_count in ipairs(sizes) do
  local iterations = line_count >= 1000000 and 1 or (line_count >= 100000 and 2 or 3)
  local text = make_text(line_count)
  local editor
  local open = measure(iterations, function() editor = tui.editor{ text = text } end)
  editor:layout{ x = 1, y = 1, w = 120, h = 40 }
  local screen = tui.screen.new(120, 40)
  local draw = measure(iterations, function() editor:draw(screen) end)

  editor:goto_line(line_count, 1)
  local edit = measure(iterations * 5, function()
    editor:insert("x")
    editor:undo()
  end)

  editor:goto_line(math.max(1, math.floor(line_count / 2)), 1)
  local search = measure(iterations, function() editor:search("050000 ") end)

  editor:goto_line(line_count, 1)
  local scroll = measure(iterations * 5, function()
    for _ = 1, 20 do editor:move_up() end
    for _ = 1, 20 do editor:move_down() end
  end)

  local path = os.tmpname()
  local save = measure(1, function() editor:save(path) end)
  os.remove(path)

  collectgarbage("collect")
  local heap_mb = collectgarbage("count") / 1024
  local rss = peak_rss_kb()
  print(string.format("%-10d %10.4f %10.4f %10.4f %10.4f %10.4f %10.4f %10.1f %12s",
    line_count, open, draw, edit, search, scroll, save, heap_mb,
    rss and string.format("%.1f", rss / 1024) or "n/a"))
  editor = nil
  text = nil
  collectgarbage("collect")
end
