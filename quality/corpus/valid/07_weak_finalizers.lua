-- Quality corpus: weak tables, ephemerons, finalizers and resurrection.
-- Finalizer order is never compared (it is not portable): only sets/counts.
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
local function full()
  collectgarbage("collect")
  collectgarbage("collect")
end

C("weak.values", function()
  local wt = setmetatable({}, { __mode = "v" })
  do local o = {} wt[1] = o end
  full()
  return wt[1] == nil
end)
C("weak.keys", function()
  local wt = setmetatable({}, { __mode = "k" })
  do local k = {} wt[k] = true end
  full()
  return next(wt) == nil
end)
C("weak.both", function()
  local wt = setmetatable({}, { __mode = "kv" })
  do local k, v = {}, {} wt[k] = v end
  full()
  return next(wt) == nil
end)
C("weak.strings.survive", function()
  local wt = setmetatable({}, { __mode = "kv" })
  wt[("key"):rep(1)] = ("value"):rep(1)
  wt[42] = true
  full()
  return wt["key"], wt[42]
end)
C("ephemeron.value.refs.key", function()
  local e = setmetatable({}, { __mode = "k" })
  do local k = {} e[k] = { ref = k } end
  full()
  return next(e) == nil
end)
C("ephemeron.chain", function()
  local e = setmetatable({}, { __mode = "k" })
  do
    local k1, k2 = {}, {}
    e[k1] = k2
    e[k2] = { k1 }
  end
  full()
  return next(e) == nil
end)
C("ephemeron.reachable.key", function()
  local e = setmetatable({}, { __mode = "k" })
  local k = {}
  e[k] = { ref = k }
  full()
  return e[k] ~= nil
end)
C("finalizer.runs", function()
  local done = false
  do setmetatable({}, { __gc = function() done = true end }) end
  full()
  return done
end)
C("finalizer.resurrection", function()
  local saved
  do
    local o = setmetatable({}, { __gc = function(self) saved = self end })
    o = nil
  end
  full()
  local resurrected = saved ~= nil
  saved = nil
  full()
  return resurrected
end)
C("finalizer.order.set", function()
  local seen = {}
  do
    for i = 1, 3 do
      setmetatable({ i = i }, { __gc = function(o) seen[#seen + 1] = o.i end })
    end
  end
  full()
  table.sort(seen)
  return #seen, table.concat(seen, ",")
end)
C("finalizer.error.swallowed", function()
  local after = false
  do setmetatable({}, { __gc = function() error("in-finalizer", 0) end }) end
  full()
  after = true
  return after
end)
C("finalizer.weak.interaction", function()
  local wt = setmetatable({}, { __mode = "v" })
  local done = false
  do
    local o = setmetatable({}, { __gc = function() done = true end })
    wt[1] = o
  end
  full()
  return done, wt[1] == nil
end)
C("gc.metatable.set.after", function()
  -- Lua 5.4: an object is marked for finalization when the metatable with
  -- __gc is set; setting it on an already-dead object is not observable here.
  local done = false
  local o = {}
  setmetatable(o, { __gc = function() done = true end })
  o = nil
  full()
  return done
end)
C("week.mode.read", function()
  local wt = setmetatable({}, { __mode = "k" })
  return getmetatable(wt).__mode
end)
