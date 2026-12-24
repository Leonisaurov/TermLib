-- Dynamic corpus: load() of fresh chunks and their environments.
local f = assert(load("return 1 + 2"))
print("arith", f())
local env = { x = 41 }
local g = assert(load("x = x + 1; return x", "chunk", "t", env))
print("env", g(), env.x)
local h = assert(load("return y", "chunk", "t", { y = "outer" }))
print("isolated", h(), y == nil)
