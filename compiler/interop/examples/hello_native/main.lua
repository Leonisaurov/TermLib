-- Example program using the native module hello.c.
local hello = require("hello")

local c = hello.newcounter(10)
print("counter:", tostring(c))
print("add 5:", c:add(5))
print("add -2:", c:add(-2))

print("join:", hello.join({ "a", "b", "c" }, "-"))

print("protect ok:", hello.protect(function() return "fine" end))
print("protect err:", hello.protect(function() error("boom") end))

local f = hello.closure(41)
print("closure:", f(), f(), f())

local ref = hello.store({ x = 7 })
local got = hello.fetch(ref)
print("ref:", got.x)
print("ref is gone:", hello.fetch(ref) == nil)

print("ident:", hello.ident("same") == "same")
print("typeof counter:", hello.typeof(c))
print("typeof light:", hello.typeof(hello.ident(c) and 1 or 2))

c = nil
collectgarbage()
print("after gc")
