local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end
print(fact(10))
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
print(fib(15))
local function tail(n, acc) if n == 0 then return acc end return tail(n - 1, acc + n) end
print(tail(100000, 0))
local function multi() return 1, 2, 3 end
print(multi())
print((multi()))
local a, b, c, d = multi()
print(a, b, c, d)
local function va(...)
  local n = select("#", ...)
  local first = ...
  return n, first, ...
end
print(va(10, 20, 30))
print(va())
local counter = 0
local function inc() counter = counter + 1 return counter end
print(inc(), inc(), counter)
local obj = { value = 41 }
function obj:get() return self.value end
function obj.static() return "static" end
print(obj:get(), obj.static())
local make = function(x) return function(y) return x + y end end
local add5 = make(5)
print(add5(3))
print(pcall(multi))
local function outer()
  local function inner(n) if n == 0 then return "done" end return inner(n - 1) end
  return inner(50)
end
print(outer())

-- a long __call chain over a tail call shifts one value per link (the tail
-- buffer must grow with the chain; calls.lua builds 10000 links)
local function target(...) return select("#", ...) end
local obj = target
for i = 1, 200 do obj = setmetatable({}, { __call = obj }) end
print("call chain", obj(1, 2, 3))
