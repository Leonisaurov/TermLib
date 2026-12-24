-- Dynamic corpus: load() errors are values, not aborts.
local f, err = load("return +")
print("syntax", f == nil, type(err))
local g, err2 = load("error('boom')")
print("runtime", g ~= nil, err2 == nil)
local ok, msg = pcall(g)
print("pcall", ok, msg)
