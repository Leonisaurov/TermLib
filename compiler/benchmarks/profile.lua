-- Per-stage profile of the compiler pipeline on the `compile` workload.
--
-- The same program runs interpreted and natively, so the per-stage times
-- are directly comparable: each stage is timed with os.clock around the
-- exact module call the driver makes, with the same source and the same
-- number of iterations as benchmarks/compile.lua.
--
--   lua5.4 compiler/benchmarks/profile.lua
--   lua5.4 compiler/tools/luanc.lua compile compiler/benchmarks/profile.lua \
--     --root compiler/src -o /tmp/profile && /tmp/profile
--
-- PROFILE_N overrides the iteration count, PROFILE_GC=collect forces a
-- full collection between iterations (isolates GC work from stage time).

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
-- Only the interpreted run needs a search path: a native executable has
-- the modules compiled in (and no package.path).
if package.path then
  package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path
end

local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local verify = require("luanc.ir.verify")
local types = require("luanc.analysis.types")
local fold = require("luanc.optimize.fold")
local dce = require("luanc.optimize.dce")

local iterations = tonumber(os.getenv("PROFILE_N") or "") or 8
-- PROFILE_SKIP=types,dce skips stages (attribution of time and allocations).
local skip = {}
for name in (os.getenv("PROFILE_SKIP") or ""):gmatch("[^,]+") do skip[name] = true end
-- PROFILE_GC=collect forces a full collection between iterations;
-- PROFILE_GC=off stops the collector entirely (isolates how much time the
-- stages spend inside the GC; memory grows, so use fewer iterations).
local gc_mode = os.getenv("PROFILE_GC") or "on"
local collect_between = gc_mode == "collect"
if gc_mode == "off" then collectgarbage("stop") end

-- Same source as benchmarks/compile.lua.
local parts = { "local t = {}" }
for i = 1, 120 do
  parts[#parts + 1] = string.format(
    "local x%d = %d + %d * 2\nif x%d > 10 then t[%d] = x%d else t[%d] = -x%d end", i, i, i, i, i, i, i, i)
end
parts[#parts + 1] = "return t"
local src = table.concat(parts, "\n")

local order = { "parse", "resolve", "lower", "verify", "fold", "types", "dce" }
local total = {}
local function timeit(name, f)
  local t0 = os.clock()
  local r = f()
  total[name] = (total[name] or 0) + (os.clock() - t0)
  return r
end

local functions, instrs = 0, 0
local mem0 = collectgarbage("count")
for _ = 1, iterations do
  local chunk = timeit("parse", function() return parser.parse(src, "@bench.lua") end)
  local resolved = timeit("resolve", function() return resolver.resolve(chunk, "@bench.lua") end)
  local lowered = timeit("lower", function() return lower.lower(resolved, { source = "@bench.lua" }) end)
  if not skip.verify then timeit("verify", function() return verify.verify_all(lowered) end) end
  if not skip.fold then timeit("fold", function() return fold.run(lowered) end) end
  if not skip.types then timeit("types", function() return types.analyze(lowered) end) end
  if not skip.dce then timeit("dce", function() return dce.run(lowered) end) end
  functions = functions + #lowered.functions
  for _, fn in ipairs(lowered.functions) do
    for _, b in ipairs(fn.blocks) do instrs = instrs + #b.instrs end
  end
  if collect_between then collectgarbage("collect") end
end
if gc_mode == "off" then
  collectgarbage("restart")
  collectgarbage("collect")
end
local mem1 = collectgarbage("count")
collectgarbage("collect")
local mem2 = collectgarbage("count")

print(string.format("profile: %d iterations, %d functions, %d instrs", iterations, functions, instrs))
local sum = 0
for _, name in ipairs(order) do
  local ms = (total[name] or 0) * 1000
  sum = sum + ms
  print(string.format("  %-8s %9.1f ms", name, ms))
end
print(string.format("  %-8s %9.1f ms", "total", sum))
print(string.format("memory: start %.0fKB, after runs %.0fKB, after collect %.0fKB",
  mem0, mem1, mem2))
