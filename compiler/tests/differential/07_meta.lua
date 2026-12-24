local mt = {
  __index = function(t, k) return "missing:" .. k end,
  __newindex = function(t, k, v) rawset(t, k, v * 2) end,
  __add = function(a, b) return a.v + b.v end,
  __sub = function(a, b) return a.v - b.v end,
  __mul = function(a, b) return a.v * b.v end,
  __div = function(a, b) return a.v / b.v end,
  __mod = function(a, b) return a.v % b.v end,
  __pow = function(a, b) return a.v ^ b.v end,
  __unm = function(a) return -a.v end,
  __concat = function(a, b) return tostring(a.v) .. "|" .. tostring(b.v) end,
  __eq = function(a, b) return a.v == b.v end,
  __lt = function(a, b) return a.v < b.v end,
  __le = function(a, b) return a.v <= b.v end,
  __len = function(a) return 99 end,
  __tostring = function(a) return "V(" .. a.v .. ")" end,
  __call = function(self, x) return self.v + x end,
}
local a = setmetatable({ v = 6 }, mt)
local b = setmetatable({ v = 3 }, mt)
print(a + b, a - b, a * b, a / b, a % b, a ^ b)
print(-a, a .. b, a == b, a < b, a <= b, #a, tostring(a), a(10))
a.z = 21
print(rawget(a, "z"), a.z)
print(a.nope)
local c = setmetatable({}, { __index = { inherited = "yes" } })
print(c.inherited)
local store = {}
local d = setmetatable({}, { __newindex = store })
d.x = 1
print(rawget(d, "x"), store.x)
local e1 = setmetatable({ v = 1 }, { __eq = mt.__eq })
local e2 = setmetatable({ v = 1 }, { __eq = mt.__eq })
print(e1 == e2)
local same = setmetatable({ v = 2 }, { __eq = mt.__eq })
print(same == same)
local fallback = setmetatable({}, { __index = setmetatable({}, { __index = function() return "deep" end }) })
print(fallback.anything)
print(getmetatable("x") ~= nil, getmetatable(1))
local protected = setmetatable({}, { __metatable = "locked" })
print(getmetatable(protected))
-- __name affects tostring (but not type())
local named = setmetatable({}, { __name = "Widget" })
print((tostring(named):gsub("0x%x+", "0xADDR")))
print(type(named))
-- metatables on values of a basic type (debug.setmetatable)
local tmt = { __index = function(a, b) return a + b end,
              __len = function(x) return math.floor(x) end }
debug.setmetatable(10, tmt)
print(getmetatable(-2) == tmt, (10)[3], (10)["3"], #3.45)
debug.setmetatable(10, nil)
print(getmetatable(10))
