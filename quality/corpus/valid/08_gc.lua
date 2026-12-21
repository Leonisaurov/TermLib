-- Quality corpus: garbage collector control. Memory values are never
-- compared exactly (only invariants); mode switches run at the end.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  return tostring(v)
end
local function C(tag, f)
  io.write("CASE ", tag, "\n")
  local r = table.pack(pcall(f))
  if not r[1] then
    if type(r[2]) == "string" then print("  ERROR <string>") else print("  ERROR " .. fmt(r[2])) end
    return
  end
  local parts = {}
  for i = 2, r.n do parts[#parts + 1] = fmt(r[i]) end
  print("  " .. table.concat(parts, "\t"))
end

C("count.positive", function() return type(collectgarbage("count")) == "number" and collectgarbage("count") > 0 end)
C("isrunning", function() return collectgarbage("isrunning") end)
C("stop.restart", function()
  collectgarbage("stop")
  local stopped = collectgarbage("isrunning")
  collectgarbage("restart")
  local running = collectgarbage("isrunning")
  return stopped, running
end)
C("step", function() return type(collectgarbage("step")) end)
C("step.size", function() return type(collectgarbage("step", 100)) end)
C("collect.returns", function() return select("#", collectgarbage("collect")) end)
C("count.grows", function()
  local before = collectgarbage("count")
  local t = {}
  for i = 1, 20000 do t[i] = "s" .. i end
  local after = collectgarbage("count")
  t = nil
  collectgarbage("collect")
  return after > before, collectgarbage("count") < after
end)
C("weak.cleared.by.collect", function()
  local wt = setmetatable({}, { __mode = "v" })
  do local o = {} wt[1] = o end
  collectgarbage("collect")
  return wt[1] == nil
end)
C("bad.option", function() return collectgarbage("nonsense") end)

-- Mode switches at the end: they change collector state for later cases.
C("mode.incremental", function()
  local r = table.pack(collectgarbage("incremental"))
  return r.n, type(r[1])
end)
C("mode.generational", function()
  local r = table.pack(collectgarbage("generational"))
  local g = collectgarbage("isrunning")
  collectgarbage("incremental")
  return r.n, type(r[1]), g
end)
