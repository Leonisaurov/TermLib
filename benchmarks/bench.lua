-- TermLib / luamake micro-benchmarks.
-- Run: lua benchmarks/bench.lua [--repeat N]
-- Times use os.clock (CPU time), which is appropriate for benchmarks.

local root = (arg and arg[0] or ""):match("^(.*)[/\\]benchmarks[/\\][^/\\]*$") or "."
if root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

local function now() return os.clock() end

local results = {}

local function bench(name, iterations, fn)
  -- warm up
  fn()
  local start = now()
  for _ = 1, iterations do fn() end
  local elapsed = now() - start
  results[#results + 1] = {
    name = name,
    iterations = iterations,
    seconds = elapsed,
    per_op = elapsed / iterations,
  }
end

local function report()
  print(string.format("%-34s %10s %14s", "benchmark", "ops", "us/op"))
  for _, r in ipairs(results) do
    print(string.format("%-34s %10d %14.2f", r.name, r.iterations, r.per_op * 1e6))
  end
  local f = io.open("/proc/self/status", "r")
  if f then
    for line in f:lines() do
      local kb = line:match("^VmHWM:%s+(%d+)")
      if kb then print(string.format("peak memory: %.1f MB", tonumber(kb) / 1024)) end
    end
    f:close()
  end
end

-- 1. screen creation
bench("screen.new 200x60", 50, function()
  local s = tui.screen.new(200, 60)
  s:print(1, 1, "x")
end)

-- 2. full paint of a dense screen
local dense = tui.screen.new(200, 60)
for y = 1, 60 do
  dense:print(1, y, string.rep("texto 日本 abc ", 15), "bold cyan")
end
bench("render full paint 200x60", 100, function()
  local _ = dense:render(nil)
end)

-- 3. diff render: change 5 cells in a 200x60 screen
local prev = tui.screen.new(200, 60)
for y = 1, 60 do
  prev:print(1, y, string.rep("línea de fondo ", 13))
end
local cur = tui.screen.new(200, 60)
for y = 1, 60 do
  cur:print(1, y, string.rep("línea de fondo ", 13))
end
cur:print(10, 10, "CAMBIADO", "red")
bench("render diff 5 cells", 500, function()
  local _ = cur:render(prev)
end)

-- 4. input parser throughput
local input = tui.keys
local stream = "\27[A\27[B\27[C\27[Dabc\3\27[<0;10;5M\27[200~paste\27[201~"
bench("parser.feed (23 events)", 2000, function()
  local parser = input.Parser.new()
  local _ = parser:feed(stream)
end)

-- 5. app frames through the headless backend (draw + dispatch + diff)
local app_bench_frames = 300
bench("app headless frame", 1, function()
  local script = {}
  for _ = 1, app_bench_frames do script[#script + 1] = "" end
  local terminal = tui.terminal.new{
    backend = "headless", script = script, width = 100, height = 30,
  }
  local app = tui.app{ terminal = terminal }
  local box = tui.box{ border = "single", padding = 1 }
  box:add(tui.label("benchmark"))
  box:add(tui.list{ items = { "a", "b", "c" }, flex = 1 })
  app:set_root(box)
  app:run()
end)

-- 6. large list draw (virtualized: only visible rows are drawn)
bench("list draw 10k items", 200, function()
  local list = tui.list{ items = (function()
    local items = {}
    for i = 1, 10000 do items[i] = "item " .. i end
    return items
  end)() }
  list:layout{ x = 1, y = 1, w = 40, h = 20 }
  list.selected = 5000
  local s = tui.screen.new(40, 20)
  list:draw(s)
end)

-- 7. Unicode segmentation and width
local mixed = string.rep("héllo 日本 👨‍👩‍👧 🇪🇸 e\u{0301} ", 20)
bench("unicode.strwidth mixed", 1000, function()
  tui.unicode.strwidth(mixed)
end)
bench("unicode.clusters mixed", 1000, function()
  for _ in tui.unicode.clusters(mixed) do end
end)

-- 8. Reactive updates
bench("reactive 1k signal updates", 50, function()
  local r = tui.reactive
  local sig = r.signal(0)
  local double = r.computed(function() return sig.get() * 2 end)
  local seen = 0
  r.effect(function() seen = double.get() end)
  for i = 1, 1000 do sig.set(i) end
  assert(seen == 2000)
end)

-- 9. Layout of a wide tree
bench("box layout 50 children", 500, function()
  local box = tui.box{ border = "single", padding = 1 }
  for i = 1, 50 do box:add(tui.label("row " .. i)) end
  box:layout{ x = 1, y = 1, w = 100, h = 60 }
end)

-- 10. ScrollView drawing
local scroll_content = tui.box{}
for i = 1, 200 do scroll_content:add(tui.label("scroll line " .. i)) end
local scroll = tui.scrollview{ content = scroll_content }
scroll:layout{ x = 1, y = 1, w = 60, h = 20 }
local scroll_screen = tui.screen.new(60, 20)
bench("scroll view draw", 200, function()
  scroll:scroll_to(scroll.offset_y + 1)
  scroll:draw(scroll_screen)
end)

-- 11. Region-limited render
local region_prev = tui.screen.new(200, 60)
local region_cur = tui.screen.new(200, 60)
for y = 1, 60 do
  region_prev:print(1, y, string.rep("background ", 18))
  region_cur:print(1, y, string.rep("background ", 18))
end
region_cur:print(5, 5, "ONLY THIS CHANGES", "red")
local regions = { { x = 1, y = 4, w = 40, h = 3 } }
bench("render regional diff", 500, function()
  region_cur:render(region_prev, regions)
end)

report()
