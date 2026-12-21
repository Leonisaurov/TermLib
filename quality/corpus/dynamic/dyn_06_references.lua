-- Dynamic corpus: table identity is shared with the chunk's environment.
local t = {}
local f = assert(load("t[#t + 1] = 'x' return #t", "chunk", "t", { t = t }))
print("identity", f(), f(), #t, t[1], t[2])
local g = assert(load("t = { replaced = true } return t"))
print("reassign", g() ~= t, t.replaced == nil)
