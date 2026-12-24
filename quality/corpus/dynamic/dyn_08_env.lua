-- Dynamic corpus: a sandboxed environment really is the chunk's _ENV.
local env = { print = print }
local f = assert(load("x = 1 return x, _ENV ~= nil", "chunk", "t", env))
local x, has_env = f()
print("sandbox", x, has_env, env.x, x == nil)
local g = assert(load("return tostring", "chunk", "t", env))
print("restricted", g() == nil)
