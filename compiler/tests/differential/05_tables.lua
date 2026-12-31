local t = { 1, 2, 3 }
print(#t, t[1], t[3], t[4])
t[4] = 4
print(#t)
local m = { a = 1, b = 2 }
m.c = 3
print(m.a + m.b + m.c)
local nested = { x = { y = { z = 42 } } }
print(nested.x.y.z)
local arr = {}
for i = 1, 10 do arr[i] = i * i end
print(#arr, arr[10])
local t2 = {}
table.insert(t2, "a")
table.insert(t2, "b")
table.insert(t2, 1, "c")
print(table.concat(t2, "-"))
print(table.remove(t2), table.concat(t2, "-"))
print(table.remove(t2, 1), table.concat(t2, "-"))
local pack = table.pack(1, nil, 3)
print(pack.n, pack[1], pack[3])
print(table.unpack({ 10, 20, 30 }))
local sorted = { 5, 2, 9, 1, 7 }
table.sort(sorted)
print(table.concat(sorted, ","))
table.sort(sorted, function(a, b) return a > b end)
print(table.concat(sorted, ","))
local shared = {}
local x = shared
x.k = "v"
print(shared.k)
local holes = {}
holes[1] = "a"
holes[3] = "c"
print(type(#holes), holes[3])
-- Long strings are not interned; table lookup must still compare their
-- content when separate allocations carry equal bytes.
local long_key_a = string.rep("key-", 16) .. "tail"
local long_key_b = string.rep("key-", 16) .. "tail"
assert(long_key_a == long_key_b and not rawequal(long_key_a, long_key_b))
local long_keys = { [long_key_a] = "same-bytes" }
assert(long_keys[long_key_b] == "same-bytes")
print("equal long-string keys", long_keys[long_key_b])
print(rawget(t2, 1), rawlen({ 1, 2, 3 }))
-- ipairs goes through __index (the reference's ipairsaux is lua_geti)
local proxy = setmetatable({}, { __index = function(_, i) if i <= 3 then return i * 10 end end })
local seen = {}
for i, v in ipairs(proxy) do seen[#seen + 1] = i .. "=" .. v end
print(table.concat(seen, ","))
-- next rejects a key that is neither in the array part nor in the hash part
print((pcall(next, { 10, 20 }, 3)))
-- pairs/ipairs require an argument (nil is a value, a missing one is not)
print((pcall(pairs)))
print((pcall(ipairs)))
print((pcall(pairs, nil)))
