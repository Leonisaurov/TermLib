local function f() return 1, 2, 3 end
local function g(...) return ... end
print(g(f()))
print(f(), f())
local t = { f() }
print(#t, t[1], t[2], t[3])
local t2 = { f(), 10 }
print(#t2, t2[1], t2[2])
local a, b = f(), 10
print(a, b)
local x, y, z = 1, f()
print(x, y, z)
print((f()))
local function h() return f() end
print(h())
local q = { f(), f() }
print(#q)
local function sum(...)
  local s = 0
  for _, v in ipairs({ ... }) do s = s + v end
  return s
end
print(sum(f()), sum(f(), 10))
print(select(2, "a", "b", "c"))
print(select(-1, "a", "b", "c"))
local function passthrough(...) return select("#", ...), ... end
print(passthrough("x", nil, "z"))
local w = { 1, 2, 3 }
local p, r = table.unpack(w)
print(p, r)
print(table.unpack(w, 2))
local function noresults() end
local nr = { noresults() }
print(#nr)
print((noresults()))
