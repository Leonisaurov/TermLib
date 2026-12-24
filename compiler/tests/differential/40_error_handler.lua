-- Error handlers, debug.traceback and __close frames (G12 conformance)
local function show(...)
  local t = {...}
  for i = 1, select("#", ...) do t[i] = tostring(t[i]) end
  print(table.concat(t, "|"))
end
local function func2close(f) return setmetatable({}, {__close = f}) end

-- the message handler runs at the error point, with the erroring frames alive
local function foo()
  local x <close> = func2close(function() error("@x123") end)
end
print(xpcall(foo, debug.traceback))

-- the handler sees error C, the failing Lua level, xpcall C and main
print(xpcall(function() error("boom") end, function(e)
  for i = 1, 8 do
    local d = debug.getinfo(i, "nSl")
    if not d then break end
    print("frame", i, d.what, tostring(d.name), d.namewhat, d.currentline)
  end
  return e
end))

-- an error in the handler retries it until the reference gives up
show(xpcall(function() error("boom") end, function(e) error("handler") end))
show(xpcall(function() error("boom") end, function() end))
show(xpcall(function() error("boom") end, function() return 1, 2, 3 end))

-- xpcall validates its handler before running the function
local ran = false
show(pcall(xpcall, function() ran = true end, 3))
print("ran", ran)
show(pcall(xpcall, function() ran = true end))
show(pcall(xpcall))
show(pcall(xpcall, function() end, setmetatable({}, {__call = function() end})))

-- error during close unwinding is processed by the handler
local function baz()
  local x <close> = func2close(function(_, msg)
    print("innermsg", msg)
    error("closee")
  end)
  error("orig")
end
print(xpcall(baz, debug.traceback))

-- an inner pcall catches its errors and does not invoke the outer handler
print(xpcall(function()
  print(pcall(function() error("inner") end))
  error("outer")
end, function(e) return "H:" .. tostring(e) end))

-- error levels and non-string error objects
local function e1() error("m1", 1) end
local function e2() error("m2", 2) end
local function e3() error("m3", 3) end
local function e0() error("m0", 0) end
local function eneg() error("mneg", -1) end
local function caller1() e1() end
local function caller2() e2() end
local function caller3() e3() end
show(pcall(caller1))
show(pcall(caller2))
show(pcall(caller3))
show(pcall(e0))
show(pcall(eneg))
show(pcall(function() error("m2b", 2) end))
show(pcall(function() error(4) end))
local ok4, er4 = pcall(function() error({tag = "t"}) end)
show(ok4, er4.tag)

-- tail calls to C functions keep the call-site name and source level
local function t1() return error("boo") end
show(pcall(t1))
local s = debug.setuservalue
local function t2() return s(io.stdin) end
show(pcall(t2))
local function t3() return debug.setuservalue(io.stdin) end
show(pcall(t3))
local function c3() return pcall(3) end
show(c3())

-- assert variants
show(pcall(assert, false))
show(pcall(assert, false, "X"))
show(pcall(assert, false, nil))
show(pcall(assert))
show(pcall(function() assert(false) end))

-- debug.setuservalue argument checks (light userdata and missing value)
local id = debug.upvalueid(load("local a=1 return function() return a end")(), 1)
show(pcall(debug.setuservalue, id, {}))
show(pcall(function() return debug.setuservalue(id, {}) end))
show(pcall(debug.setuservalue, io.stdin))
show(pcall(function() debug.setuservalue(io.stdin) end))
show(debug.getuservalue(id), debug.setuservalue(io.stdin, 10))

-- debug.traceback message and level handling
local function tb()
  return debug.traceback()
end
print(string.format("%q", tb()))
print(string.format("%q", debug.traceback("")))
print(string.format("%q", debug.traceback("hi")))
print(string.format("%q", debug.traceback(42)))
print(debug.traceback(true))
print(type(debug.traceback({})))
print(string.format("%q", debug.traceback("hi", 0)))
print(string.format("%q", debug.traceback(nil, -1)))
show(pcall(debug.traceback, "hi", "x"))
show(pcall(debug.traceback, "hi", 1.5))
local ok, msg = (function() return pcall end)()(debug.traceback)
show(ok, string.find(msg, "pcall") ~= nil)

-- metamethod frames in tracebacks
local mi = setmetatable({}, {__index = function() error("idx") end})
print(xpcall(function() return mi.x end, debug.traceback))
local ma = setmetatable({}, {__add = function() error("add") end})
print(xpcall(function() return ma + 1 end, debug.traceback))
local mc = setmetatable({}, {__call = function() error("call") end})
print(xpcall(function() return mc() end, debug.traceback))

-- a tail-called C function keeps the Lua frame below it
local function tailtb() return debug.traceback("tail") end
print(string.format("%q", tailtb()))

-- suspended coroutine levels and traceback
local co = coroutine.create(function(x)
  local a = x + 1
  coroutine.yield(a)
  return a
end)
coroutine.resume(co, 10)
print(string.format("%q", debug.traceback(co)))
show(debug.getinfo(co, 0, "nSl").what, tostring(debug.getinfo(co, 0, "nSl").name),
  debug.getinfo(co, 1, "nSl").what)
local an, av = debug.getlocal(co, 1, 2)
show(an, av)
print(debug.setlocal(co, 0, 1, 5))

-- a constant-folded local still has its value for debug.getlocal
local function constlocal(a)
  local x = 7
  local n1, v1 = debug.getlocal(1, 1)
  local n2, v2 = debug.getlocal(1, 2)
  return n1, v1, n2, v2
end
show(constlocal(3))

-- a message handler left by a suspended xpcall does not process __close errors
local c = coroutine.create(function()
  local x <close> = setmetatable({}, {__close = function() error(134) end})
  xpcall(coroutine.yield, function() return "XXX" end)
end)
coroutine.resume(c)
print(coroutine.close(c))

-- a load reader that returns a non-string reports the caller's position
print(pcall(function() return load(function() return {} end) end))
print("=== done")
