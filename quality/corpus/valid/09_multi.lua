-- Quality corpus: multiple results and adjust rules.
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

local function three() return 1, 2, 3 end
local function none() end
local function one() return "x" end

C("return.all", function() return three() end)
C("return.parenthesized", function() return (three()) end)
C("arg.last", function() return select("#", 0, three()) end)
C("arg.middle", function() return select("#", three(), 0) end)
C("arg.only", function() return select("#", three()) end)
C("arg.none", function() return select("#", none()) end)
C("table.last", function() local t = { three() } return #t, t[1], t[2], t[3] end)
C("table.middle", function() local t = { three(), 0 } return #t, t[1], t[2] end)
C("table.explicit", function() local t = { (three()) } return #t, t[1] end)
C("select.index", function() return select(2, three()), select(-1, three()), select(-2, three()) end)
C("select.zero", function() return select(0, three()) end)
C("pcall.multi", function() local ok, a, b, c = pcall(three) return ok, a, b, c end)
C("pcall.error.multi", function() local ok, a, b = pcall(function() return error("e", 0) end) return ok, type(a), b end)
C("assign.more", function() local a, b, c = three() return a, b, c end)
C("assign.fewer", function() local a = three() return a end)
C("assign.last.expands", function() local a, b, c = 0, three() return a, b, c end)
C("assign.middle.truncates", function() local a, b, c = three(), 0 return a, b, c end)
C("method.multi", function()
  local o = { three = three }
  return o:three()
end)
C("string.find.multi", function() return ("abc"):find("b") end)
C("next.multi", function()
  local k, v = next({ only = 7 })
  return k, v
end)
C("and.or.adjust", function() return select("#", three() and three()), select("#", none() or three()) end)
C("vararg.forward", function(...)
  local function count(...) return select("#", ...) end
  return count(...), count(three())
end)
C("unpack.range", function()
  local t = { 10, 20, 30 }
  return table.unpack(t), table.unpack(t, 2), table.unpack(t, 1, 5)
end)
C("pack", function()
  local p = table.pack(three())
  return p.n, p[1], p[3]
end)
C("many.results", function()
  local function many(n)
    if n == 0 then return end
    return n, many(n - 1)
  end
  return select("#", many(300))
end)
C("tail.multi", function()
  local function inner() return 7, 8, 9 end
  local function outer() return inner() end
  return outer()
end)
C("xor.swap", function() local a, b = 1, 2; a, b = b, a; return a, b end)
C("error.no.value", function() local ok, e = pcall(error) return ok, e == nil end)
