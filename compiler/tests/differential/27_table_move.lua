-- table.move: same table, destination table, overlapping ranges in both
-- directions, empty ranges, and the argument checks.
local t = { 1, 2, 3, 4, 5 }
print("start", table.concat(t, ","))
local r = table.move(t, 2, 4, 1)
print("same", r == t, table.concat(t, ","))

local d = table.move({ 1, 2, 3 }, 1, 3, 2, { "x" })
print("dest", table.concat(d, ",", 1, 4))

local o = { 1, 2, 3, 4 }
table.move(o, 1, 3, 2)
print("overlap up", table.concat(o, ","))

local b = { 1, 2, 3, 4 }
table.move(b, 2, 4, 1)
print("overlap down", table.concat(b, ","))

local z = { 1, 2 }
table.move(z, 2, 1, 1)
print("empty", table.concat(z, ","))

local h = table.move({}, 1, 2, 2)
print("holes", h[2], h[3])

-- Only the booleans: the third call succeeds and returns a table.
local function ok(...) return (pcall(...)) end
print("errors", ok(table.move, {}, 1, 2, 3, 4), ok(table.move, {}, 1, math.maxinteger, 2),
  ok(table.move, {}, 1, 1, math.maxinteger))

-- table.remove: the default position is #t (so a[0] is removed when #t is
-- 0) and an explicit position is valid up to #t + 1 (official nextvar.lua)
local rem0 = { [0] = "ban" }
print("remove0", #rem0, table.remove(rem0), rem0[0])
local rem = { 1, 2, 3 }
print("remove4", table.remove(rem, 4), #rem, rem[1], rem[2], rem[3])
local rem2 = { 1, 2, 3 }
local okr = pcall(table.remove, rem2, 5)
print("remove5", okr, #rem2)
print("remove empty", table.remove({}))

-- the table library honors metamethods (official nextvar.lua/sort.lua)
local store = {}
local proxy = setmetatable({}, {
  __len = function () return #store end,
  __index = function (_, k) return store[k] end,
  __newindex = function (_, k, v) store[k] = v end,
})
for i = 1, 3 do table.insert(proxy, i) end
print("proxy insert", #proxy, table.concat(proxy, ","))
table.insert(proxy, 1, 0)
print("proxy insert1", table.concat(proxy, ","))
print("proxy remove", table.remove(proxy, 1), table.concat(proxy, ","))
local ro = setmetatable({}, { __index = { 10, 20, 30 } })
local dst = {}
table.move(ro, 1, 3, 1, dst)
print("proxy move", table.concat(dst, ","))

-- the first empty position wraps at maxinteger (luaL_intop)
local wrap = setmetatable({}, {
  __len = function () return math.maxinteger end,
  __index = rawget, __newindex = rawset,
})
table.insert(wrap, 20)
local wk, wv = next(wrap)
print("insert wrap", wk, wv)
