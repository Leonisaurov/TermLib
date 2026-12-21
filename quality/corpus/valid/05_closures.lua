-- Quality corpus: closures and upvalues.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  if type(v) == "function" then return "<function>" end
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

C("shared.upvalue", function()
  local n = 0
  local function inc() n = n + 1 end
  local function get() return n end
  inc(); inc()
  return get(), n
end)
C("fresh.loop.cell", function()
  local fs = {}
  for i = 1, 3 do fs[i] = function() return i end end
  return fs[1](), fs[2](), fs[3]()
end)
C("fresh.while.cell", function()
  local fs = {}
  local i = 0
  while i < 3 do
    i = i + 1
    local x = i
    fs[i] = function() return x end
  end
  return fs[1](), fs[2](), fs[3]()
end)
C("repeat.scope", function()
  local f
  local n = 0
  repeat
    local x = n
    f = function() return x end
    n = n + 1
  until x >= 2
  return f()
end)
C("recursive.local", function()
  local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end
  return fact(6)
end)
C("sibling.share", function()
  local v = 0
  local function a() v = v + 1 return v end
  local function b() v = v * 10 return v end
  return a(), b(), a()
end)
C("upvalue.chain", function()
  local x = 1
  local function outer()
    local function inner() return x end
    x = x + 1
    return inner
  end
  local f = outer()
  x = x + 10
  return f()
end)
C("env.upvalue", function()
  local _ENV = { y = 5 }
  local function f() return y end
  return f()
end)
C("many.upvalues", function()
  local a1, a2, a3, a4, a5, a6, a7, a8, a9, a10 = 1, 2, 3, 4, 5, 6, 7, 8, 9, 10
  local function sum() return a1 + a2 + a3 + a4 + a5 + a6 + a7 + a8 + a9 + a10 end
  a10 = 100
  return sum()
end)
C("vararg.copy", function()
  local function f(...)
    local n = select("#", ...)
    local t = { ... }
    return n, t[1], t[n]
  end
  return f("a", "b", "c")
end)
C("closure.identity", function()
  local function mk() return function() end end
  local a, b = mk(), mk()
  return a == a, a == b
end)
C("upvalue.in.table", function()
  local fs = {}
  for i = 1, 3 do
    fs[i] = function() return i * i end
  end
  return fs[1]() + fs[2]() + fs[3]()
end)
C("goto.closes.upvalue", function()
  local f
  do
    local x = 1
    f = function() return x end
    goto out
  end
  ::out::
  return f()
end)
