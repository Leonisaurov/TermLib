-- Initial SDK benchmarks: native C function call overhead versus a Lua
-- function, and userdata creation.  Numbers are machine-dependent; the
-- methodology is recorded in BENCHMARKS.md.
local bench = require("bench")

local N = 1000000

local function lua_noop() end
local function lua_add(a, b) return a + b end

local function measure(name, f)
  collectgarbage("collect")
  local t0 = os.clock()
  f()
  local dt = os.clock() - t0
  print(string.format("%-24s %8.1f ns/op  %10.0f ops/s", name, dt / N * 1e9, N / dt))
end

measure("lua noop", function() for _ = 1, N do lua_noop() end end)
measure("C noop", function() for _ = 1, N do bench.noop() end end)
measure("lua add", function() for _ = 1, N do lua_add(1, 2) end end)
measure("C add", function() for _ = 1, N do bench.add(1, 2) end end)
measure("C userdata", function() for _ = 1, N do bench.newud() end end)
measure("C ref+unref", function() for _ = 1, N do bench.refroundtrip() end end)
