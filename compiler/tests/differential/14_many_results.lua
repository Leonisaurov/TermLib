-- All-results calls are bounded by the shared stack, not by a frame
-- margin: thousands of results flow through calls, constructors,
-- pcall and tail chains.
local function many(n)
  local t = {}
  for i = 1, n do t[i] = i end
  return table.unpack(t)
end

print(select("#", many(300)))
print(select("#", many(5000)))

local t = { many(300) }
print(#t, t[1], t[300])

local big = { many(20000) }
print(#big, big[19999], big[20000])

local function count(...) return select("#", ...) end
print(count(many(400)))

local function sum(first, ...)
  local s = first or 0
  for _, v in ipairs({ ... }) do s = s + v end
  return s
end
print(sum(many(100)))

local ok, n = pcall(function() return many(250) end)
print(ok, n)

local ok2, a, b, c = pcall(many, 10)
print(ok2, a, b, c)

local ok3, err = pcall(function() error("boom") end)
-- Error message wording is not a compatibility contract (L-017): both
-- sides must merely report failure carrying the raised value.
print(ok3, tostring(err):find("boom", 1, true) ~= nil)

local function tail(n) return many(n) end
local function chain(n) return tail(n) end
print(select("#", chain(150)))

local function f(a, b, c) return a + b + c end
local function g() return 1, 2 end
print(f(3, g()))

local function forward(...) return ... end
print(select("#", forward(many(120))))

-- expansion only applies to the last constructor item
local mixed = { many(3), 99 }
print(#mixed, mixed[1], mixed[2])
