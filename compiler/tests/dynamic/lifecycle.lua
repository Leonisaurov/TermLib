-- Executable-memory / closure lifetime stress for Native Dynamic.
-- Run with LUANC_DYNCACHE_BUDGET=0 so every load compiles in memory and the
-- installed-program index is reused only in process.  Deterministic output.
local hits = 0
-- Reuse of a few in-memory programs across GC cycles: reopening a cached
-- program while the GC sweeps the previous dead closures.
for round = 1, 40 do
  for k = 1, 4 do
    local f = assert(load("local k = " .. k .. " return k * 10"))
    hits = hits + f()
  end
  collectgarbage("collect")
end
print("reopen", hits)

-- A loaded closure stays valid (and its native mapping stays alive) while
-- other chunks are loaded and collected.
local keep = assert(load("local n = 0 return function(d) n = n + d return n end"))()
for i = 1, 30 do
  assert(load("return " .. i))()
  collectgarbage("collect")
end
print("keep", keep(2), keep(3))

-- Suspended coroutine running a loaded chunk across GC and resumption.
local co = coroutine.create(load("return function(x) local a = x + 1; local got = coroutine.yield(a); return got * 2 end"))
local okc, fn = coroutine.resume(co)
assert(okc and type(fn) == "function")
local co2 = coroutine.create(fn)
local ok1, yielded = coroutine.resume(co2, 4)
print("yield1", ok1, yielded)
for i = 1, 20 do assert(load("return " .. i))() end
collectgarbage("collect")
local ok2, final = coroutine.resume(co2, 7)
print("yield2", ok2, final)
print("status", coroutine.status(co2))

-- Many independent closures of the same loaded chunk share one program.
local maker = assert(load("return function(v) return v + 1 end"))
local fs = {}
for i = 1, 50 do fs[i] = maker() end
collectgarbage("collect")
local sum = 0
for i = 1, 50 do sum = sum + fs[i](i) end
print("closures", sum)
