-- Quality corpus: coroutines.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  if type(v) == "function" then return "<function>" end
  if type(v) == "thread" then return "<thread>" end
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

C("basic", function()
  local co = coroutine.create(function(a, b)
    local c = coroutine.yield(a + b, a - b)
    return c * 2
  end)
  local ok1, x, y = coroutine.resume(co, 10, 4)
  local ok2, z = coroutine.resume(co, 7)
  local ok3 = coroutine.resume(co)
  return ok1, x, y, ok2, z, ok3
end)
C("status", function()
  local co = coroutine.create(function() coroutine.yield() end)
  local s1 = coroutine.status(co)
  coroutine.resume(co)
  local s2 = coroutine.status(co)
  coroutine.resume(co)
  local s3 = coroutine.status(co)
  return s1, s2, s3
end)
C("running", function()
  local main_thread, ismain = coroutine.running()
  local inside
  local co = coroutine.create(function()
    local th, m = coroutine.running()
    inside = (m == false) and (th ~= nil)
  end)
  coroutine.resume(co)
  return type(main_thread) == "thread", ismain, inside
end)
C("isyieldable", function()
  local main = coroutine.isyieldable()
  local inside, nested
  local co = coroutine.create(function()
    inside = coroutine.isyieldable()
    local co2 = coroutine.create(function() nested = coroutine.isyieldable() end)
    coroutine.resume(co2)
  end)
  coroutine.resume(co)
  return main, inside, nested
end)
C("wrap", function()
  local gen = coroutine.wrap(function(n)
    for i = 1, n do coroutine.yield(i * i) end
    return "done"
  end)
  return gen(3), gen(), gen(), gen()
end)
C("yield.across.pcall", function()
  local co = coroutine.create(function()
    local ok, v = pcall(function() return coroutine.yield("from-pcall") end)
    return ok, v
  end)
  local _, y = coroutine.resume(co)
  local ok, a, b = coroutine.resume(co, "back")
  return y, ok, a, b
end)
C("error.in.coroutine", function()
  local co = coroutine.create(function() error("boom", 0) end)
  local ok, err = coroutine.resume(co)
  return ok, type(err)
end)
C("resume.dead", function()
  local co = coroutine.create(function() return 1 end)
  coroutine.resume(co)
  local ok = coroutine.resume(co)
  return ok
end)
C("resume.running", function()
  local co
  co = coroutine.create(function() return coroutine.resume(co) end)
  local ok, a, b = coroutine.resume(co)
  return ok, a, b
end)
C("close.pending", function()
  local log = {}
  local co = coroutine.create(function()
    local x <close> = setmetatable({}, { __close = function() log[#log + 1] = "closed" end })
    coroutine.yield("pause")
  end)
  coroutine.resume(co)
  local ok = coroutine.close(co)
  return ok, log[1], coroutine.status(co)
end)
C("close.dead.noerror", function()
  local co = coroutine.create(function() return 1 end)
  coroutine.resume(co)
  return coroutine.close(co)
end)
C("close.error.state", function()
  local co = coroutine.create(function() error("inner", 0) end)
  coroutine.resume(co)
  local ok, err = coroutine.close(co)
  return ok, type(err)
end)
C("nested.coroutines", function()
  local outer = coroutine.create(function()
    local inner = coroutine.create(function() coroutine.yield("inner-yield") return "inner-done" end)
    local _, v = coroutine.resume(inner)
    coroutine.yield(v .. "-outer")
    local _, w = coroutine.resume(inner)
    return w
  end)
  local _, a = coroutine.resume(outer)
  local _, b = coroutine.resume(outer)
  return a, b
end)
C("yield.in.sort.comparator", function()
  local co = coroutine.create(function()
    table.sort({ 3, 1, 2 }, function(a, b) coroutine.yield() return a < b end)
  end)
  local ok = coroutine.resume(co)
  return ok
end)
C("yield.in.gsub.replacement", function()
  local co = coroutine.create(function()
    ("abc"):gsub("%a", function(c) coroutine.yield(c) return c end)
  end)
  local ok = coroutine.resume(co)
  return ok
end)
C("wrap.error", function()
  local f = coroutine.wrap(function() error("wrapped", 0) end)
  return pcall(f)
end)
C("many.resumes", function()
  local co = coroutine.create(function()
    local acc = 0
    while true do acc = acc + coroutine.yield(acc) end
  end)
  local last
  for i = 1, 50 do
    local _, v = coroutine.resume(co, i)
    last = v
  end
  return last
end)
C("resume.extra.values", function()
  local co = coroutine.create(function(...) return select("#", ...), ... end)
  return coroutine.resume(co, 1, nil, 3, nil)
end)
