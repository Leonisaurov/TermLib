-- luamake: dynamic parallel task scheduler.
-- Ready tasks are launched immediately when a slot is free (no rigid
-- batches). Processes are managed by shared/process.lua: real OS processes,
-- polled through status/output files. Lua coroutines are not used as a
-- substitute for parallelism.
--
-- Priority is the length of the critical path below a task (longest chain of
-- dependents), so tasks that unlock more work start first.

local process = require("shared.process")
local log = require("luamake.log")

local M = {}

local Scheduler = {}
Scheduler.__index = Scheduler

function M.new(opts)
  opts = opts or {}
  return setmetatable({
    jobs = math.max(1, opts.jobs or 1),
    dry_run = opts.dry_run or false,
    verbose = opts.verbose or false,
    keep_going = opts.keep_going or false,
    poll_interval = opts.poll_interval or 0.02,
    failed = false,
    errors = {},
    stats = nil,
  }, Scheduler)
end

local function compute_levels(tasks)
  local n = #tasks
  local dependents, indegree = {}, {}
  for i = 1, n do
    dependents[i] = {}
    indegree[i] = #(tasks[i].deps or {})
  end
  for i = 1, n do
    for _, dep in ipairs(tasks[i].deps or {}) do
      if dependents[dep] then dependents[dep][#dependents[dep] + 1] = i end
    end
  end
  local order, queue, head = {}, {}, 1
  for i = 1, n do
    if indegree[i] == 0 then queue[#queue + 1] = i end
  end
  while head <= #queue do
    local i = queue[head]
    head = head + 1
    order[#order + 1] = i
    for _, j in ipairs(dependents[i]) do
      indegree[j] = indegree[j] - 1
      if indegree[j] == 0 then queue[#queue + 1] = j end
    end
  end
  if #order < n then
    error("luamake scheduler: dependency cycle", 0)
  end
  local level = {}
  for idx = #order, 1, -1 do
    local i = order[idx]
    local best = 0
    for _, j in ipairs(dependents[i]) do
      local l = level[j] or 1
      if l > best then best = l end
    end
    level[i] = best + 1
  end
  return level
end

--- Run tasks: { name, cmd?, run?, deps? = {indices}, on_success?, on_failure? }.
-- Returns true when everything succeeded.
function Scheduler:run(tasks)
  local n = #tasks
  local state = {}    -- nil | "running" | "done" | "failed"
  local running = {}  -- job -> task index
  local running_count = 0
  local ready = {}
  local pending = {}
  local remaining = n
  local stats = {
    total = n, started = 0, succeeded = 0, failed = 0, skipped = 0,
    max_concurrency = 0, polls = 0,
  }
  self.stats = stats

  local level = compute_levels(tasks)

  local function insert_ready(i)
    local pos = #ready + 1
    for k, other in ipairs(ready) do
      if level[i] > level[other] or (level[i] == level[other] and i < other) then
        pos = k
        break
      end
    end
    table.insert(ready, pos, i)
  end

  local function deps_state(i)
    local all_done, any_failed = true, false
    for _, dep in ipairs(tasks[i].deps or {}) do
      if state[dep] == "failed" then any_failed = true end
      if state[dep] ~= "done" then all_done = false end
    end
    return all_done, any_failed
  end

  local function fail(i, output)
    if state[i] == "failed" then return end
    state[i] = "failed"
    remaining = remaining - 1
    self.failed = true
    stats.failed = stats.failed + 1
    if output == "a dependency failed" or output == "skipped after a failure" then
      stats.skipped = stats.skipped + 1
    end
    self.errors[#self.errors + 1] = { task = tasks[i], output = output or "" }
    if tasks[i].on_failure then tasks[i].on_failure(tasks[i]) end
  end

  local function succeed(i)
    state[i] = "done"
    remaining = remaining - 1
    stats.succeeded = stats.succeeded + 1
    if tasks[i].on_success then tasks[i].on_success(tasks[i]) end
  end

  local function promote()
    local changed = true
    while changed do
      changed = false
      local still = {}
      for _, j in ipairs(pending) do
        local all_done, dep_failed = deps_state(j)
        if dep_failed then
          fail(j, "a dependency failed")
          changed = true
        elseif all_done then
          insert_ready(j)
          changed = true
        else
          still[#still + 1] = j
        end
      end
      pending = still
    end
  end

  for i = 1, n do
    if #(tasks[i].deps or {}) == 0 then
      insert_ready(i)
    else
      pending[#pending + 1] = i
    end
  end

  local function launch()
    while running_count < self.jobs and #ready > 0 do
      local i = table.remove(ready, 1)
      if self.failed and not self.keep_going then
        fail(i, "skipped after a failure")
      elseif self.dry_run then
        print("would run: " .. (tasks[i].cmd or tasks[i].name))
        succeed(i)
      elseif tasks[i].run then
        local ok, err = pcall(tasks[i].run, tasks[i])
        if ok then succeed(i) else fail(i, tostring(err)) end
      else
        log.debug("start: " .. tasks[i].cmd)
        local job = process.spawn(tasks[i].cmd)
        if not job then
          fail(i, "could not start process")
        else
          running[job] = i
          running_count = running_count + 1
          state[i] = "running"
          stats.started = stats.started + 1
        end
      end
      if running_count > stats.max_concurrency then stats.max_concurrency = running_count end
    end
  end

  local idle_polls = 0
  local max_sleep = math.max(self.poll_interval, 0.05)
  while remaining > 0 do
    if os.getenv("LUAMAKE_DEBUG") then
      print(string.format("loop remaining=%d ready=%d pending=%d running=%d",
        remaining, #ready, #pending, running_count))
    end
    launch()
    promote()
    if running_count > 0 then
      local finished = false
      for job, i in pairs(running) do
        local job_state, code = job:poll()
        if job_state == "exited" then
          running[job] = nil
          running_count = running_count - 1
          local output = job:stdout() .. job:stderr()
          job:cleanup()
          if code == 0 then
            succeed(i)
          else
            fail(i, output)
          end
          finished = true
        end
      end
      if finished then
        idle_polls = 0
      else
        -- Back off the sleep between polls: short jobs are noticed in a few
        -- milliseconds, long compiles do not spawn a `sleep` shell 50 times a
        -- second.
        local delay = math.min(max_sleep, 0.005 * (2 ^ math.min(idle_polls, 4)))
        idle_polls = idle_polls + 1
        process.sleep(delay)
      end
      stats.polls = stats.polls + 1
      if os.getenv("LUAMAKE_DEBUG") then
        for job, idx in pairs(running) do
          local f = io.open(job.status_path, "r")
          print(string.format("  job %d pid=%s status_file=%s", idx,
            tostring(job:pid()), f and (f:read("*l") or "empty") or "missing"))
          if f then f:close() end
        end
      end
    elseif #ready == 0 and #pending == 0 and remaining > 0 then
      error("luamake scheduler: dependency cycle", 0)
    end
  end

  return not self.failed
end

M.Scheduler = Scheduler

return M
