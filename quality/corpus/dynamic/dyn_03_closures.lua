-- Dynamic corpus: closures created at run time share their upvalues.
local function make()
  local n = 0
  return function() n = n + 1 return n end, function() return n end
end
local inc, get = make()
print("shared", inc(), inc(), get())
local f = assert(load("local a = ...; return function() a = a + 1 return a end"))
local c = f(10)
print("upvalue", c(), c())
