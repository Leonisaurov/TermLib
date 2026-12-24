-- Static resolution of load("literal") (G4.2): the compiled chunk behaves
-- like the reference's loaded chunk.
local f = load("return 1 + 2")
print(f())

-- every evaluation creates an independent closure
local g = load("return x")
local h = load("return x")
print(g == h, g ~= nil)

-- explicit environment, evaluated at load time
local env = { x = 41 }
local k = load("return x + 1", "chunk", "t", env)
env.x = 100 -- must not be observed: _ENV was captured at load time
print(k())

-- varargs flow into the chunk
local v = load("return ...")
print(v(1, 2, 3))

-- runtime errors inside the chunk are ordinary errors
local e = load("error('boom')")
local ok, err = pcall(e)
print(ok, (tostring(err):gsub("^.-:%d+: ", "")))

-- a chunk that does not parse returns nil plus a message
local bad, msg = load("return +")
print(bad == nil, type(msg))

-- binary-only mode keeps the strict behavior (both give nil)
local bm = load("return 1", "c", "b")
print(bm == nil)

-- nested loads resolve too
local n = load("local inner = load('return 7') return inner()")
print(n())

-- a chunk using ... and multiple returns
local multi = load("return 1, 2, 3")
print(multi())

-- <close> inside a loaded chunk
local closed = load("local x <close> = setmetatable({}, {__close = function() print('closed') end}) return 'body'")
print(closed())

-- a loaded chunk exposes _ENV as its first upvalue, named _ENV (the
-- official locals.lua checks this); the environment is the global table
-- unless one is given
local un, uv = debug.getupvalue(load("local t = 3; a = t"), 1)
print("load upvalue", un, type(uv), uv == _G)
local myenv = { marker = true }
local en, ev = debug.getupvalue(load("x = 1", "c", "t", myenv), 1)
print("load env", en, ev == myenv)
