-- SDK benchmarks: the cost of the C boundary against the equivalent Lua
-- operation, plus a few runtime primitives a game leans on.  Every case runs
-- REPS times and reports the median with the min..max spread (a shared
-- machine has noise; a single run is not a result).  Numbers are
-- machine-dependent; the methodology and a recorded run are in
-- BENCHMARKS.md.
local bench = require("bench")

local N = 1000000
local REPS = 5

local function lua_noop() end
local function lua_add(a, b) return a + b end
local function lua_method(t, v) return t.field + v end

local function median(xs)
  local s = {}
  for i, v in ipairs(xs) do s[i] = v end
  table.sort(s)
  return s[math.floor(#s / 2) + 1]
end

local function measure(name, f)
  local ns = {}
  for rep = 1, REPS do
    collectgarbage("collect")
    local t0 = os.clock()
    f()
    ns[rep] = (os.clock() - t0) / N * 1e9
  end
  local lo, hi = ns[1], ns[1]
  for _, v in ipairs(ns) do
    if v < lo then lo = v end
    if v > hi then hi = v end
  end
  print(string.format("%-26s %8.1f ns/op  (%.1f..%.1f)  %10.0f ops/s",
    name, median(ns), lo, hi, 1e9 / median(ns)))
end

local obj = { field = 10 }

measure("lua noop", function() for _ = 1, N do lua_noop() end end)
measure("C noop", function() for _ = 1, N do bench.noop() end end)
measure("lua add", function() for _ = 1, N do lua_add(1, 2) end end)
measure("C add", function() for _ = 1, N do bench.add(1, 2) end end)
measure("lua method", function() for _ = 1, N do lua_method(obj, 1) end end)
measure("C userdata", function() for _ = 1, N do bench.newud() end end)
measure("C ref+unref", function() for _ = 1, N do bench.refroundtrip() end end)
measure("C string arg", function() for _ = 1, N do bench.strlen("benchmark") end end)
measure("lua table insert", function()
  local t = {}
  for i = 1, N do t[i] = i end
end)
measure("lua pcall", function() for _ = 1, N do pcall(lua_noop) end end)
measure("lua coroutine", function()
  for _ = 1, N do
    local co = coroutine.create(function() coroutine.yield(1) end)
    coroutine.resume(co)
  end
end)
measure("lua closure", function()
  local x = 0
  for _ = 1, N do
    local f = function() return x end
    x = f()
  end
end)
measure("lua string.format", function() for i = 1, N do string.format("%d", i) end end)
