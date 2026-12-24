-- How much memory one loaded native module costs.  Loaded code is never
-- unloaded (L-035), so this is the price of every distinct chunk a long
-- running program loads.  Reports the Lua heap growth (collectgarbage) and
-- the process RSS growth (the module's mapped code) per module after a full
-- GC.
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
