-- Debug hooks in AOT code (G10): line, count, call and return events.
-- Event granularity is not a contract (the AOT backend fires line events
-- per source line and counts instructions approximately), so this test
-- prints only facts the reference and LuaNC must agree on: which event
-- kinds were seen, the mask bookkeeping, and that hooks keep working after
-- an error caught by pcall.

local seen = {}
local function hook(e, l)
  seen[e] = (seen[e] or 0) + 1
  if e == "line" then
    assert(type(l) == "number")
  else
    assert(l == nil)
  end
end

local function f(n)
  local x = n + 1
  return x
end

-- line events fire while the hook is set
debug.sethook(hook, "l")
assert(f(2) == 3)
debug.sethook()
print("line", seen.line ~= nil, seen["call"] == nil, seen["return"] == nil)

-- call and return events
seen = {}
debug.sethook(hook, "cr")
f(1)
debug.sethook()
print("callret", seen["call"] ~= nil, seen["return"] ~= nil, seen.line == nil)

-- count events
seen = {}
debug.sethook(hook, "", 10)
for i = 1, 200 do local x = i * 2 end
debug.sethook()
print("count", seen["count"] ~= nil, seen.line == nil)

-- gethook bookkeeping
local h, mask, count = debug.gethook()
print("empty", h)
debug.sethook(hook, "crl", 25)
h, mask, count = debug.gethook()
print("set", h == hook, mask, count)
debug.sethook()
h, mask, count = debug.gethook()
print("cleared", h)

-- a hook error is a normal error: pcall catches it, hooks keep working
local armed = false
debug.sethook(function () if armed then armed = false; error("hook boom", 0) end end, "l")
local ok, err = pcall(function ()
  armed = true
  local x = 1
  return x
end)
debug.sethook()
print("hook error", ok, err)
local after = 0
debug.sethook(function () after = after + 1 end, "l")
local y = 1 + 1
debug.sethook()
print("hooks alive", after > 0)

-- hooks are per thread
local co = coroutine.create(function ()
  local inside = {}
  debug.sethook(function (e) inside[e] = true end, "l")
  local z = 1 + 1
  debug.sethook()
  coroutine.yield(inside.line == true)
end)
local okc, saw = coroutine.resume(co)
print("thread hook", okc, saw)

-- a hook that calls pcall stays inside the hook (no re-entry)
local nested = 0
debug.sethook(function ()
  nested = nested + 1
  local ok = pcall(function () error("inside", 0) end)
  assert(not ok)
end, "l")
local q = 1 + 1
debug.sethook()
print("nested hook", nested >= 1, nested < 50)

-- an empty mask turns hooks off, hook function included
debug.sethook(hook, "")
print("empty mask", debug.gethook())

-- a tail call emits 'tail call' (not call+return) and the callee does not
-- announce a call event of its own
local tev = {}
debug.sethook(function (e) tev[#tev + 1] = e end, "cr")
local function g() return 1 end
local function tf() return g() end
tf()
debug.sethook()
local tails, tailpos = 0, nil
for i, e in ipairs(tev) do
  if e == "tail call" then tails = tails + 1; tailpos = i end
end
print("tail", tails == 1, tailpos ~= nil and tev[tailpos + 1] == "return")

-- the hook always receives two arguments (event, line or nil)
local argc
debug.sethook(function (...) argc = select("#", ...) end, "l")
local w = 1 + 1
debug.sethook()
print("hook argc", argc)

-- debug.getinfo/getlocal/setlocal on a suspended thread.  At a plain yield
-- the reference numbers level 0 from the C function yield and level 1 from
-- the Lua function; the runtime materializes a synthetic C frame for it.
local co2 = coroutine.create(function (a, b)
  local x = a + b
  coroutine.yield(x)
  return x * 2
end)
coroutine.resume(co2, 3, 4)
print("thread getinfo", debug.getinfo(co2, 0).what, debug.getinfo(co2, 1).what)
print("thread local", debug.getlocal(co2, 1, 1), debug.getlocal(co2, 1, 2), debug.getlocal(co2, 1, 3))
print("thread set", debug.setlocal(co2, 1, 3, 100))
print("thread resume", coroutine.resume(co2))

-- debug.getinfo 'n': the name used at the call site (local, field, method,
-- global; nothing for an upvalue call or a tail call, like the reference)
local function named() local r = debug.getinfo(1, "n"); return r.name, r.namewhat end
print("name local", named())
local nt = { m = named }
print("name field", nt.m())
print("name method", nt:m())
_G.named_global = named
print("name global", named_global())
local nup = named
local function outer() return nup() end
print("name upvalue", outer())
print("name tail", (function() return named() end)())

-- sethook requires a mask string when a hook is given, and a non-positive
-- count is reported by gethook but enables no count events
local function hk() end
print("mask required", (pcall(debug.sethook, hk)))
debug.sethook(hk, "l", -1)
local gh, gm, gc = debug.gethook()
print("negative count", gh == hk, gm, gc)
debug.sethook()

-- an out-of-range level is an error; the C level of a suspended thread has
-- no locals, and setlocal on it reports the reference's temporary name
local co3 = coroutine.create(function () coroutine.yield() end)
coroutine.resume(co3)
print("level range", (pcall(debug.getlocal, co3, 9, 1)))
print("c level", debug.getlocal(co3, 0, 1))
print("c set", debug.setlocal(co3, 0, 1, 5))

-- level 0 of the running thread is this C function
local si = debug.getinfo(0)
print("self info", si.what, si.currentline)

-- the resumer is suspended inside the C function resume: seen from the
-- coroutine, level 0 of the main thread is C and level 1 is the main chunk
local mainth = coroutine.running()
local co4 = coroutine.create(function ()
  local a = debug.getinfo(mainth, 0)
  local b = debug.getinfo(mainth, 1)
  coroutine.yield(a and a.what, b and b.what)
end)
print("resumer levels", coroutine.resume(co4))

-- the exact event trace of a coroutine under a "clr" hook, C functions
-- included (official coroutine.lua)
local trace_co = coroutine.create(function ()
  coroutine.yield(10)
  return 20
end)
local trace = {}
debug.sethook(trace_co, function (e) trace[#trace + 1] = e end, "clr")
repeat until not coroutine.resume(trace_co)
debug.sethook(trace_co)
print("trace", table.concat(trace, " "))

-- the currentline of an outer level is the call it is suspended in
local function probe_outer()
  local function inner()
    return debug.getinfo(2, "l").currentline
  end
  local call = debug.getinfo(1, "l").currentline + 1
  local got = inner()
  return got, call
end
local got, call = probe_outer()
print("outer currentline", got == call)
