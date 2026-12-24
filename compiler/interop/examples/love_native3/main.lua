-- LOVE Native L3 fixture: threads.  An original LÖVE game whose whole point
-- is that several engine threads run compiled game modules and talk to the
-- main state through channels.
--
-- What it exercises, each one visible in the state log:
--   love.thread.newThread   four workers run worker.lua from their own states
--   love.thread.newChannel  request and result channels between states
--   love.thread.getChannel  a named channel shared by every state
--   AOT modules in threads  the worker body is compiled into the executable
--                           (the game ships no Lua source in Native mode)
--   thread errors           failing.lua raises; getError() and the
--                           love.threaderror callback both see it
--   termination             every worker is stopped and joined
--   restart                 the game restarts itself once and notices it
--
-- The same source runs unchanged in conventional LÖVE 11.5 (where the worker
-- body is read from worker.lua) and in LOVE Native.

local WORKERS = 4
local JOBS = 48
local LOG = "run.log"
local RESTART_MARK = "l3_restarted.txt"
local AUTO_FRAMES = tonumber(os.getenv("LOVE_NATIVE_AUTO_FRAMES") or "") or 0

local state = {
  frames = 0, results = 0, checksum = 0, sequential = 0, equal = false,
  workers = 0, stopped = 0, named = 0, named_ok = false,
  error_seen = false, error_message = "", callback_error = "",
  restarted = false, reason = "auto",
}

local function sequential_sum()
  local sum = 0
  for i = 1, JOBS do sum = sum + i * i end
  return sum
end

-- The pool: every worker takes jobs from `req`, answers on `res` and drops a
-- residue on the named channel.  Channels are shared memory between states.
local function run_pool()
  local req = love.thread.newChannel()
  local res = love.thread.newChannel()
  local named = love.thread.getChannel("l3-shared")
  named:clear()
  local threads = {}
  for i = 1, WORKERS do
    local t = love.thread.newThread("worker.lua")
    t:start(req, res)
    threads[i] = t
  end
  for i = 1, JOBS do req:push(i) end
  for i = 1, WORKERS do req:push("stop") end
  local results, done, sum = 0, 0, 0
  while results < JOBS or done < WORKERS do
    local v = res:demand()
    if v == "done" then
      done = done + 1
    else
      sum = sum + v
      results = results + 1
    end
  end
  for i = 1, WORKERS do threads[i]:wait() end
  local named_sum, named_n = 0, 0
  while named_n < JOBS do
    named_sum = named_sum + named:demand()
    named_n = named_n + 1
  end
  state.workers = WORKERS
  state.results = results
  state.checksum = sum
  state.sequential = sequential_sum()
  state.equal = sum == state.sequential
  state.named = named_sum
  -- Sum of (i*i) % 7 for i = 1..JOBS, computed here as the reference.
  local ref = 0
  for i = 1, JOBS do ref = ref + (i * i) % 7 end
  state.named_ok = named_sum == ref
  local stopped = 0
  for i = 1, WORKERS do if not threads[i]:isRunning() then stopped = stopped + 1 end end
  state.stopped = stopped
end

-- One thread that fails: the error must reach the main state.
local function run_failing()
  local bad = love.thread.newThread("failing.lua")
  bad:start()
  bad:wait()
  local msg = bad:getError()
  state.error_seen = msg ~= nil and #msg > 0
  state.error_message = (msg or ""):gsub("%s+", " "):sub(1, 80)
end

function love.threaderror(thread, err)
  state.callback_error = tostring(err):gsub("%s+", " "):sub(1, 80)
end

function love.load()
  love.window.setTitle("LOVE Native - L3")
  run_pool()
  run_failing()
  state.restarted = love.filesystem.getInfo(RESTART_MARK) ~= nil
  if not state.restarted then
    love.filesystem.write(RESTART_MARK, "1")
  end
end

local function report()
  local fields = {
    ("reason=%s"):format(state.reason),
    ("workers=%d"):format(state.workers),
    ("jobs=%d"):format(JOBS),
    ("results=%d"):format(state.results),
    ("checksum=%d"):format(state.checksum),
    ("sequential=%d"):format(state.sequential),
    ("equal=%s"):format(tostring(state.equal)),
    ("named=%d"):format(state.named),
    ("named_ok=%s"):format(tostring(state.named_ok)),
    ("stopped=%d"):format(state.stopped),
    ("error_seen=%s"):format(tostring(state.error_seen)),
    ("error_message=%s"):format(state.error_message:gsub(" ", "_")),
    ("callback_error=%s"):format(state.callback_error == "" and "none" or state.callback_error:gsub(" ", "_")),
    ("restart=%s"):format(state.restarted and "second_boot" or "first_boot"),
    ("frames=%d"):format(state.frames),
  }
  -- Appended: a restart boots the game again in the same process and both
  -- boots must stay in the log.
  love.filesystem.append(LOG, table.concat(fields, " ") .. "\n")
  print(table.concat(fields, " "))
end

function love.update(dt)
  state.frames = state.frames + 1
  -- The threaderror event is delivered by the event loop: give it a few
  -- frames to arrive before the report.
  if state.frames == 5 then
    report()
    if not state.restarted then
      -- The restart is the last check: a new boot must see the marker.
      love.event.quit("restart")
    end
  elseif state.frames > 5 and (AUTO_FRAMES > 0 and state.frames >= AUTO_FRAMES) then
    love.event.quit()
  end
end

function love.draw()
  love.graphics.print(("threads: %d workers, checksum %d, error: %s"):format(
    state.workers, state.checksum, state.error_seen and "seen" or "none"), 20, 20)
end

function love.keypressed(key)
  if key == "escape" then state.reason = "escape"; love.event.quit() end
end
