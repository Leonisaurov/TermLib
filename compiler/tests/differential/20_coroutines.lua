-- Coroutines: native threads on separate C stacks (D-013).
-- Compared byte for byte with the reference interpreter (stdout +
-- exit code), so nothing here depends on addresses or timings.

-- 1. basic yield/return values and status transitions
local co = coroutine.create(function(a, b)
  assert(coroutine.isyieldable())
  local c = coroutine.yield(a + b, a - b)
  local d, e = coroutine.yield(c * 2)
  return d + e, "end"
end)
print(type(co), coroutine.status(co))
print(coroutine.resume(co, 10, 4))     -- true 14 6
print(coroutine.status(co))
print(coroutine.resume(co, 3))          -- true 6
print(coroutine.resume(co, 20, 22))     -- true 42 end
print(coroutine.status(co), coroutine.resume(co))  -- dead, false ...

-- 2. running() identity and isyieldable
local main, ismain = coroutine.running()
print(type(main), ismain, coroutine.isyieldable())

-- 3. suspension from nested functions
local function deep(n)
  if n == 0 then return coroutine.yield("bottom") end
  return deep(n - 1) .. "!"
end
local co2 = coroutine.create(function() return deep(3) end)
print(coroutine.resume(co2))            -- true bottom
print(coroutine.resume(co2, "x"))       -- true x!!!

-- 4. yield across pcall and xpcall (allowed in 5.4)
local co3 = coroutine.create(function()
  local ok, v = pcall(function() return coroutine.yield("in pcall") end)
  print("pcall:", ok, v)
  local ok2, v2 = xpcall(function() return coroutine.yield("in xpcall") end,
    function(e) return "handled: " .. tostring(e) end)
  print("xpcall:", ok2, v2)
  return "done"
end)
print(coroutine.resume(co3))
print(coroutine.resume(co3, "value for pcall"))
print(coroutine.resume(co3, "value for xpcall"))
print(coroutine.resume(co3))

-- 5. errors inside a coroutine come back as resume results
local co4 = coroutine.create(function()
  error({ code = 7 })
end)
local ok4, err4 = coroutine.resume(co4)
print(ok4, type(err4), err4.code)
print(coroutine.status(co4))

-- error after a yield, with the coroutine leaving a to-be-closed behind
local closed = {}
local co5 = coroutine.create(function()
  local x <close> = setmetatable({}, { __close = function(_, e) closed[#closed + 1] = tostring(e) end })
  coroutine.yield("suspended")
  error("late failure")
end)
print(coroutine.resume(co5))
print(coroutine.resume(co5))
print(#closed)

-- 6. nested coroutines: normal status in the chain
local inner
local outer = coroutine.create(function()
  print("outer sees inner:", coroutine.status(inner))
  local ok, v = coroutine.resume(inner)
  print("outer resumed inner:", ok, v)
  print("after inner yields, inner is", coroutine.status(inner))
  coroutine.yield("outer yields")
  return "outer done"
end)
inner = coroutine.create(function()
  print("inner sees outer:", coroutine.status(outer))
  coroutine.yield("inner yields")
  return "inner done"
end)
print(coroutine.resume(outer))
print(coroutine.resume(outer))
print(coroutine.resume(outer))

-- 7. wrap: arguments, results and error propagation
local w = coroutine.wrap(function(x)
  local y = coroutine.yield(x + 1)
  return y * 2
end)
print(w(1))
print(w(10))
local we = coroutine.wrap(function() error("wrapped failure") end)
local okw, errw = pcall(we)
print(okw, (tostring(errw):gsub("^.-: ", "")))  -- strip position prefix

-- 8. close: suspended, dead and error states
local co6 = coroutine.create(function()
  local log = {}
  local a <close> = setmetatable({}, { __close = function() log[#log + 1] = "a" end })
  local b <close> = setmetatable({}, { __close = function(_, e) log[#log + 1] = "b:" .. tostring(e ~= nil) end })
  coroutine.yield(log)
  return "unreachable"
end)
local ok6, log6 = coroutine.resume(co6)
print(ok6, table.concat(log6, ","))
print(coroutine.close(co6))
print(coroutine.status(co6))
print(coroutine.resume(co6))

local co7 = coroutine.create(function() error("dies with error") end)
coroutine.resume(co7)
local ok7, err7 = coroutine.close(co7)
print(ok7, (tostring(err7):gsub("^.-: ", "")))
print(coroutine.close(co7))            -- second close is clean

-- close of a never-started coroutine
local co8 = coroutine.create(function() return 1 end)
print(coroutine.close(co8), coroutine.status(co8))

-- 9. shared closures across coroutines
local acc = 0
local function bump() acc = acc + 1; return acc end
local c1 = coroutine.wrap(function() for _ = 1, 3 do bump() coroutine.yield(acc) end end)
local c2 = coroutine.wrap(function() bump() coroutine.yield(acc) bump() end)
print(c1(), c2(), c1(), c2(), c1())

-- 10. threads as values: tables, equality, tostring shape
local set = {}
set[co] = "first"
print(set[co], type(co))
print(co == co, co == co2)
print((tostring(co):gsub("0x%x+", "0xADDR")))
print(select("#", tostring(co2)))

-- 11. unreachable coroutines are collectable
local weak = setmetatable({}, { __mode = "v" })
local live
do
  local dead = coroutine.create(function() end)
  coroutine.resume(dead)
  weak[1] = dead
  live = coroutine.create(function() coroutine.yield() end)
  coroutine.resume(live)
  weak[2] = live
end
collectgarbage("collect")
collectgarbage("collect")
print(weak[1], weak[2] ~= nil, coroutine.status(live))

-- a cycle through a coroutine is collected too
local w2 = setmetatable({}, { __mode = "v" })
do
  local holder = {}
  local cyc = coroutine.create(function() coroutine.yield(holder) end)
  holder.co = cyc
  coroutine.resume(cyc)
  w2[1] = cyc
end
collectgarbage("collect")
collectgarbage("collect")
print(w2[1])

-- 12. producer/consumer iterator
local function range(n)
  return coroutine.wrap(function()
    for i = 1, n do coroutine.yield(i) end
  end)
end
local sum = 0
for i in range(5) do sum = sum + i end
print("sum", sum)

-- 13. yield limits: main thread and non-yieldable C boundaries
print(pcall(coroutine.yield, 1))
local co9 = coroutine.create(function()
  print("yieldable at start", coroutine.isyieldable())
  local ok, err = pcall(function()
    table.sort({ 3, 1, 2 }, function(a, b) coroutine.yield() return a < b end)
  end)
  print("sort cmp:", ok, (tostring(err):gsub("^.-: ", "")))
  print("yieldable again", coroutine.isyieldable())
  local ok2, err2 = pcall(function()
    local t = setmetatable({}, { __close = function() coroutine.yield() end })
    do local x <close> = t end
  end)
  print("close:", ok2, (tostring(err2):gsub("^.-: ", "")))
end)
print(coroutine.resume(co9))

-- 14. controlled stack exhaustion inside a coroutine: catchable
local co10 = coroutine.create(function()
  local function rec(n) return 1 + rec(n + 1) end
  local ok, err = pcall(rec, 1)
  return ok, tostring(err)
end)
local ok10, a10, b10 = coroutine.resume(co10)
print(ok10, a10, b10)

-- 15. resume with many values and return many values
local co11 = coroutine.create(function(...)
  local n = select("#", ...)
  local r = { coroutine.yield(n, ...) }
  return #r, r[1], r[#r]
end)
print(coroutine.resume(co11, 1, 2, 3))
print(coroutine.resume(co11, "a", "b", "c"))

-- 16. an uncaught error leaves pending <close> variables to close
local log16 = {}
local co12 = coroutine.create(function()
  local x <close> = setmetatable({}, { __close = function(_, e) log16[#log16 + 1] = "closed:" .. tostring(e ~= nil) end })
  error("pending")
end)
local ok12, err12 = coroutine.resume(co12)
print(ok12, (tostring(err12):gsub("^.-: ", "")))
print("closed before close:", #log16)
local okc, errc = coroutine.close(co12)
print(okc, (tostring(errc):gsub("^.-: ", "")), table.concat(log16, ","))

-- 17. a failing __close during coroutine.close replaces the error
local co13 = coroutine.create(function()
  local x <close> = setmetatable({}, { __close = function() error("close failed") end })
  error("original")
end)
coroutine.resume(co13)
local okd, errd = coroutine.close(co13)
print(okd, (tostring(errd):gsub("^.-: ", "")))
-- coroutine.wrap must keep the error object on every run (QA-003)
local lost = 0
for i = 1, 200 do
  local f = coroutine.wrap(function() error("wrapped", 0) end)
  local ok, err = pcall(f)
  if ok or err ~= "wrapped" then lost = lost + 1 end
  if i % 50 == 0 then collectgarbage("step") end
end
print("lost", lost)

-- pcall as the entry function of a coroutine: there is no Lua frame below
-- it, and its error path used to pop an uninitialised frame
local pco = coroutine.create(pcall)
local pa, pb, pc = coroutine.resume(pco, function() error({code = 7}, 0) end)
print("pcall entry", pa, pb, type(pc))

-- an infinite recursion of coroutines fails like the reference: the C-call
-- limit is shared (official coroutine.lua).  The message accumulates one
-- position per wrap level in the reference, so only its content is checked.
local inf
inf = function (x) coroutine.wrap(x)(x) end
local oki, erri = pcall(inf, inf)
print("infinite", oki, tostring(erri):match("C stack overflow") ~= nil)
