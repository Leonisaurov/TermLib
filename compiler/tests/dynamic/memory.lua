-- How much memory one loaded JIT chunk adds after the fast compiler is
-- warm.  JIT program mappings are unmapped when their last closure is
-- swept, but allocator/arenas can retain pages; this bounds the per-chunk
-- heap and RSS growth a long-running program sees.  Reports Lua heap growth
-- (collectgarbage) and process RSS growth per chunk after a full GC.
local function rss_kb()
  local f = io.open("/proc/self/status", "r")
  if not f then return nil end
  local kb
  for line in f:lines() do
    local v = line:match("^VmRSS:%s*(%d+)")
    if v then kb = tonumber(v) break end
  end
  f:close()
  return kb
end

-- Prime the in-process fast compiler and its module mapping before the
-- baseline so the measurement is one loaded chunk, not the compiler.
local warm_src = "return 0"
local warm = assert(load(warm_src))
assert(warm() == 0)
collectgarbage("collect")
local heap0, rss0 = collectgarbage("count"), rss_kb()
local n = 20
for i = 1, n do
  local f = assert(load("return " .. i))
  assert(f() == i)
end
collectgarbage("collect")
local heap1, rss1 = collectgarbage("count"), rss_kb()
io.stderr:write(string.format("per-module kb %.1f rss %.1f\n",
  (heap1 - heap0) / n, ((rss1 or 0) - (rss0 or 0)) / n))
