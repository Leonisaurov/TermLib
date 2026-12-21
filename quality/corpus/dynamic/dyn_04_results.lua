-- Dynamic corpus: multiple results through load, pack and select.
local f = assert(load("return 1, nil, 3"))
local r = table.pack(f())
print("pack", r.n, r[1], r[2], r[3])
print("select", select("#", f()))
local g = assert(load("return (function() return 7, 8 end)()"))
print("tail", g())
