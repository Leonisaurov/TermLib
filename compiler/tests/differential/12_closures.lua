local function make()
  local fs = {}
  for i = 1, 3 do fs[i] = function() return i end end
  return fs
end
local fs = make()
print(fs[1](), fs[2](), fs[3]())
local function counter()
  local n = 0
  return function() n = n + 1 return n end, function() return n end
end
local inc, get = counter()
print(inc(), inc(), get())
local function pair()
  local x = 0
  return function() x = x + 1 end, function() return x end
end
local bump, read = pair()
bump(); bump()
print(read())
local f
do
  local v = "kept"
  f = function() return v end
end
collectgarbage()
print(f())
local acc = {}
for i = 1, 3 do
  acc[i] = function() return i * 10 end
end
print(acc[1](), acc[2](), acc[3]())
local function adder(x)
  return function(y)
    x = x + y
    return x
  end
end
local add = adder(10)
print(add(1), add(2))
local shared = 0
local function one() shared = shared + 1 end
local function two() shared = shared + 10 end
one(); two(); one()
print(shared)
local function outer()
  local a = 1
  local function middle()
    local b = 2
    local function inner() return a + b end
    return inner
  end
  return middle()
end
print(outer()())
-- debug.getupvalue/setupvalue expose the captured cell
local x = 10
local function f() return x end
print(debug.getupvalue(f, 1))
print(debug.getupvalue(f, 2))
print(debug.setupvalue(f, 1, 42))
print(f(), x)
-- a chunk loaded without env has _ENV as its first upvalue, bound to _G
local g = load("a = 3")
local name, env = debug.getupvalue(g, 1)
print(name, env == _G)
-- debug.getinfo: source, arity and C functions
local function arity(a, b, ...) end
local i = debug.getinfo(arity, "Su")
print(i.what, i.linedefined, i.nparams, i.isvararg, i.nups, i.currentline)
local c = debug.getinfo(print, "S")
print(c.what, c.linedefined, c.source)
print(debug.getinfo(arity, "t").istailcall)
print(debug.getinfo(arity).what)
-- debug.getlocal/setlocal address registers by slot
local function frames(a)
  local b = a * 2
  return debug.getlocal(1, 1), debug.getlocal(1, 2), debug.setlocal(1, 2, 77), b
end
print(frames(5))
-- upvalue identity and join
local a = 1
local foo1 = function() return a end
local foo2 = function() return a end
print(debug.upvalueid(foo1, 1) == debug.upvalueid(foo2, 1))
print(debug.upvalueid(foo1, 1) ~= nil, debug.upvalueid(foo1, 2))
local b = 2
local foo3 = function() return b end
print(debug.upvalueid(foo1, 1) ~= debug.upvalueid(foo3, 1))
debug.upvaluejoin(foo3, 1, foo1, 1)
print(foo3(), b)
-- upvalueid is a light userdata; setuservalue/getuservalue follow 5.4
local id = debug.upvalueid(foo1, 1)
print(type(id), (tostring(id):gsub("0x%x+", "ADDR")))
print(pcall(function() return debug.setuservalue(id, {}) end))
print(debug.getuservalue(id), debug.setuservalue(io.stdin, 10))
