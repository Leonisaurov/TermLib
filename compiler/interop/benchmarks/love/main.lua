-- LOVE Native benchmark: the costs a game pays that are specific to this
-- platform - creating and closing a thread state, moving data between states
-- through a channel, a coroutine - next to the plain Lua function call.
--
-- It runs under conventional LOVE too (the same source, worker bodies on
-- disk), so the numbers can be compared.  Run it through the corpus runner,
-- which compiles every *.lua of the directory and starts the game:
--
--   love_native_corpus.sh <engine> <love-src> <build> <work> \
--     compiler/interop/benchmarks/love
--
-- It prints one "bench <name> ..." line per case and quits.
local REPS = 5

local function median(xs)
  local s = {}
  for i, v in ipairs(xs) do s[i] = v end
  table.sort(s)
  return s[math.floor(#s / 2) + 1]
end

-- ops: how many operations one call of f performs, so every row is per
-- operation even when a case needs a loop to be measurable.
local function measure(name, ops, reps, f)
  local us = {}
  for i = 1, reps do
    local t0 = love.timer.getTime()
    f()
    us[i] = (love.timer.getTime() - t0) * 1e6 / ops
  end
  local lo, hi = us[1], us[1]
  for _, v in ipairs(us) do
    if v < lo then lo = v end
    if v > hi then hi = v end
  end
  local m = median(us)
  print(string.format("bench %-24s %10.2f us/op  (%.1f..%.1f)  %8.0f ops/s",
    name, m, lo, hi, 1e6 / m))
  return m
end

local function lua_noop() end

local finished = false

function love.load()
  love.window.setTitle("LOVE Native - bench")

  -- A Lua call, the baseline of everything below.
  measure("lua call", 2000000, REPS, function()
    for _ = 1, 2000000 do lua_noop() end
  end)

  -- Thread state: start a body that returns immediately, then join it.  One
  -- full state creation, module setup, body run and close.
  measure("thread create+join", 10, REPS, function()
    for _ = 1, 10 do
      local t = love.thread.newThread("idle.lua")
      t:start()
      t:wait()
    end
  end)

  -- Two states and two channels: one request, one answer, per round trip
  -- (one channel would let the worker consume the next request instead of
  -- the answer and deadlock the benchmark).
  do
    local req = love.thread.newChannel()
    local res = love.thread.newChannel()
    local t = love.thread.newThread("echo.lua")
    t:start(req, res)
    measure("channel round trip", 5000, REPS, function()
      for _ = 1, 5000 do
        req:push(1)
        res:demand()
      end
    end)
    req:push("stop")
    t:wait()
  end

  -- Coroutine creation: one C stack each in this runtime.
  measure("coroutine create+resume", 5000, REPS, function()
    for _ = 1, 5000 do
      local co = coroutine.create(function() coroutine.yield(1) end)
      coroutine.resume(co)
    end
  end)

  -- State bookkeeping must not grow with the number of thread states that
  -- have existed: the memory after many cycles is the memory after one.
  do
    collectgarbage("collect")
    local before = collectgarbage("count")
    for _ = 1, 40 do
      local t = love.thread.newThread("idle.lua")
      t:start()
      t:wait()
    end
    collectgarbage("collect")
    local after = collectgarbage("count")
    print(string.format("bench %-24s %10.2f KB", "memory per 40 threads", after - before))
  end

  finished = true
end

-- One drawn frame after the measurements, then quit: the window has to exist
-- for the capture, and the frame is where a game would notice the state.
local frames = 0
function love.update()
  -- The harness captures the window and sends Escape; the frame cap is only
  -- a safety net for a run without a harness.
  if finished then
    frames = frames + 1
    if frames > 3600 then love.event.quit() end
  end
end

function love.draw()
  love.graphics.clear(0.15, 0.25, 0.45)
  love.graphics.print("bench: results on stdout", 20, 20)
end
