-- luamake: bounded parallel task scheduler.
-- Real parallelism comes from the operating system: each shell task is
-- started with io.popen (a separate process) and up to `jobs` of them run
-- concurrently. Lua itself only orchestrates; coroutines are not used as a
-- substitute for parallelism.

local log = require("luamake.log")

local M = {}

local STATUS_MARKER = "__LUAMAKE_STATUS__:"

local Scheduler = {}
Scheduler.__index = Scheduler

function M.new(opts)
  opts = opts or {}
  return setmetatable({
    jobs = math.max(1, opts.jobs or 1),
    dry_run = opts.dry_run or false,
    verbose = opts.verbose or false,
    failed = false,
    errors = {},
  }, Scheduler)
end

local function close_status(handle)
  local a, _, c = handle:close()
  if type(a) == "number" then return a == 0 end
  if a == true then return c == nil or c == 0 end
  return false
end

-- Lua 5.1/LuaJIT discard the child exit status in io.popen():close(), so the
-- command appends its own status marker to the captured output.
local function with_status_marker(cmd)
  return "(" .. cmd .. ") 2>&1; echo " .. STATUS_MARKER .. "$?"
end

local function extract_status(output, handle)
  local code = output:match(STATUS_MARKER .. "(%d+)%s*$")
  if code then
    output = output:gsub(STATUS_MARKER .. "%d+%s*$", "")
    return code == "0", output
  end
  return close_status(handle), output
end

--- Run tasks: a list of { name, cmd?, run?, deps? = {indices}, on_success?, on_failure? }.
-- cmd tasks run as shell processes; run tasks execute a Lua function in-process.
-- Returns true when everything succeeded.
function Scheduler:run(tasks)
  local n = #tasks
  local state = {}          -- nil | "running" | "done" | "failed"
  local handles = {}        -- ordered { index, handle }
  local remaining = n

  local function deps_done(i)
    for _, dep in ipairs(tasks[i].deps or {}) do
      if state[dep] ~= "done" then return false end
    end
    return true
  end

  local function deps_failed(i)
    for _, dep in ipairs(tasks[i].deps or {}) do
      if state[dep] == "failed" then return true end
    end
    return false
  end

  local function fail(i, output)
    state[i] = "failed"
    remaining = remaining - 1
    self.failed = true
    self.errors[#self.errors + 1] = { task = tasks[i], output = output or "" }
    if tasks[i].on_failure then tasks[i].on_failure(tasks[i]) end
  end

  local function succeed(i)
    state[i] = "done"
    remaining = remaining - 1
    if tasks[i].on_success then tasks[i].on_success(tasks[i]) end
  end

  local function launch_ready()
    for i = 1, n do
      if #handles >= self.jobs then break end
      if not state[i] then
        if deps_failed(i) then
          fail(i, "a dependency failed")
        elseif deps_done(i) then
          local task = tasks[i]
          if self.dry_run then
            print("would run: " .. (task.cmd or task.name))
            succeed(i)
          elseif task.run then
            local ok, err = pcall(task.run, task)
            if ok then
              succeed(i)
            else
              fail(i, tostring(err))
            end
          else
            log.debug("run: " .. task.cmd)
            local handle = io.popen(with_status_marker(task.cmd))
            if not handle then
              fail(i, "could not start process")
            else
              state[i] = "running"
              handles[#handles + 1] = { index = i, handle = handle }
            end
          end
        end
      end
    end
  end

  while remaining > 0 do
    launch_ready()
    if #handles > 0 then
      local item = table.remove(handles, 1)
      local raw = item.handle:read("*a") or ""
      local ok, output = extract_status(raw, item.handle)
      if ok then
        succeed(item.index)
      else
        fail(item.index, output)
      end
    elseif remaining > 0 then
      -- nothing running and nothing launchable: dependency cycle
      error("luamake scheduler: dependency cycle (tasks left: " .. remaining .. ")", 0)
    end
  end

  return not self.failed
end

M.Scheduler = Scheduler

return M
