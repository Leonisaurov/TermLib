-- Type-directed specialization must stay exact: slots whose static type
-- is stale (dynamic-result calls, varargs, cells) may never be treated as
-- integers.
local function id(...) return ... end

local function count(...) return select("#", ...) end

local acc = 0
for i = 1, 20 do
  local t = i * 2
  print(count(id({}, "x", 2.5, true))) -- dynamic results into temporary slots
  acc = acc + t
end
print(acc)

local function vtest(...)
  local a = 1
  local b = a + 1
  print(count(id(...)))
  return a + b
end
print(vtest(10, 20, 30))

local n = 1
local function inc() n = n + 1 end
inc(); inc()
print(n)

local x = 1
local y = 2.5
print(x + y, x * y, x < y, y < x, x == 1.0, x == 1)
print(math.maxinteger + 1, math.mininteger - 1)
print(7 // 2, 7 % 2, -7 // 2, -7 % 2, 7 / 2)
print(5 & 3, 5 | 3, 5 ~ 3, ~5, 1 << 62, -1 >> 1)
