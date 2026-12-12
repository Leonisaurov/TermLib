-- Shared pure-Lua process / job engine (POSIX).
--
-- Launches a command through the shell in the background, redirecting output
-- to files, so Lua can poll state without blocking:
--   * exit status   : wrapper subshell writes $? to a status file
--   * stdout/stderr : captured progressively by reading the files by offset
--   * cancellation  : kill -TERM on the shell pid (best effort)
--   * timeouts      : poll-count based deadline (no monotonic clock in Lua)
--
-- Guarantees that depend on POSIX: the shell, background jobs, `kill`,
-- `sleep`, `mktemp`. What is NOT guaranteed: signals cannot be installed or
-- handled from pure Lua, cancelling kills the launched shell (descendants may
-- survive), and there is no process-group supervision. Those limits are real
-- and documented instead of being papered over.
--
-- Used by luamake (build scheduling) and TermLib Studio (asynchronous builds).

local M = {}

local counter = 0

local function quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end
M.shell_quote = quote

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

local function mkdir_p(path)
  os.execute("mkdir -p " .. quote(path))
end

local function rm_rf(path)
  os.execute("rm -rf " .. quote(path))
end

local function make_temp_dir()
  local pipe = io.popen("mktemp -d 2>/dev/null")
  local dir
  if pipe then
    dir = pipe:read("*l")
    pipe:close()
  end
  if not dir or dir == "" then
    counter = counter + 1
    dir = (os.getenv("TMPDIR") or "/tmp") .. "/luamake-job-"
      .. tostring(os.time()) .. "-" .. counter
    mkdir_p(dir)
  end
  return dir
end

--- Sleep for the given number of seconds (POSIX `sleep`).
function M.sleep(seconds)
  os.execute("sleep " .. tostring(seconds))
end

-- ---------------------------------------------------------------------------
-- Job
-- ---------------------------------------------------------------------------

local Job = {}
Job.__index = Job
M.Job = Job

--- Launch a command. opts: cwd, env (table), timeout_ms (used by wait).
-- Returns a job or nil, error.
function M.spawn(command, opts)
  opts = opts or {}
  local dir = make_temp_dir()
  local job = setmetatable({
    dir = dir,
    command = command,
    stdout_path = dir .. "/stdout",
    stderr_path = dir .. "/stderr",
    status_path = dir .. "/status",
    pid_path = dir .. "/pid",
    stdout_offset = 0,
    stderr_offset = 0,
    stdout_chunks = {},
    stderr_chunks = {},
    state = "running",
    exit_code = nil,
    cancelled = false,
    timeout_ms = opts.timeout_ms,
  }, Job)

  local prefix = ""
  if opts.cwd then prefix = prefix .. "cd " .. quote(opts.cwd) .. " && " end
  if opts.env then
    local keys = {}
    for k in pairs(opts.env) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      prefix = prefix .. k .. "=" .. quote(opts.env[k]) .. " "
    end
  end

  local cmd = string.format(
    "%s((%s); echo $? > %s) > %s 2> %s < /dev/null & echo $! > %s",
    prefix, command,
    quote(job.status_path), quote(job.stdout_path), quote(job.stderr_path),
    quote(job.pid_path))
  os.execute(cmd)
  return job
end--- PID of the background shell, if available.
function Job:pid()
  local data = read_file(self.pid_path)
  if not data then return nil end
  return tonumber(data:match("%d+"))
end

--- Read new stdout/stderr bytes since the last call.
function Job:read_output()
  local function drain(path, offset, chunks)
    local f = io.open(path, "rb")
    if not f then return offset end
    f:seek("set", offset)
    local data = f:read("*a") or ""
    f:close()
    if #data > 0 then chunks[#chunks + 1] = data end
    return offset + #data
  end
  self.stdout_offset = drain(self.stdout_path, self.stdout_offset, self.stdout_chunks)
  self.stderr_offset = drain(self.stderr_path, self.stderr_offset, self.stderr_chunks)
end

function Job:stdout()
  return table.concat(self.stdout_chunks)
end

function Job:stderr()
  return table.concat(self.stderr_chunks)
end

--- Non-blocking state check: returns "running" or "exited", exit code.
function Job:poll()
  if self.state == "exited" then return self.state, self.exit_code end
  local status = read_file(self.status_path)
  if status then
    self.exit_code = tonumber(status:match("%-?%d+")) or -1
    self.state = "exited"
    self:read_output() -- final bytes
  elseif self.cancelled then
    -- The status file may never appear when the shell is killed. Stop
    -- pretending the OS reported an exit: synthesize a cancelled status.
    self.cancel_polls = (self.cancel_polls or 0) + 1
    if self.cancel_polls >= 25 then
      self.state = "exited"
      self.exit_code = -15
      self.synthetic_exit = true
    end
  else
    self:read_output()
  end
  return self.state, self.exit_code
end

--- Best-effort cancellation (kill -TERM on the launched shell).
function Job:cancel()
  local pid = self:pid()
  if pid and self.state ~= "exited" then
    self.cancelled = true
    os.execute("kill -TERM " .. pid .. " 2>/dev/null")
  end
end

function Job:kill()
  local pid = self:pid()
  if pid and self.state ~= "exited" then
    self.cancelled = true
    os.execute("kill -KILL " .. pid .. " 2>/dev/null")
  end
end

--- Wait for completion. Returns exit code, or nil, "timeout".
-- Time is measured in poll intervals (Lua has no monotonic clock).
function Job:wait(opts)
  opts = opts or {}
  local interval = opts.interval or 0.02
  local timeout_ms = opts.timeout_ms or self.timeout_ms
  local max_polls = timeout_ms and math.max(1, math.floor(timeout_ms / (interval * 1000))) or nil
  local polls = 0
  while true do
    local state, code = self:poll()
    if state == "exited" then return code end
    if max_polls and polls >= max_polls then
      self:cancel()
      -- give it a short grace period, then kill
      for _ = 1, 10 do
        M.sleep(interval)
        local state2, code2 = self:poll()
        if state2 == "exited" then return code2 end
      end
      self:kill()
      return nil, "timeout"
    end
    M.sleep(interval)
    polls = polls + 1
  end
end

function Job:cleanup()
  if not self.cleaned then
    self.cleaned = true
    rm_rf(self.dir)
  end
end

--- Wait, collect the output and remove the temporary files.
function Job:collect(opts)
  local code, err = self:wait(opts)
  self:read_output()
  local result = {
    code = code,
    error = err,
    stdout = self:stdout(),
    stderr = self:stderr(),
    cancelled = self.cancelled,
  }
  self:cleanup()
  return result
end

-- ---------------------------------------------------------------------------
-- Manager: several concurrent jobs
-- ---------------------------------------------------------------------------

local Manager = {}
Manager.__index = Manager
M.Manager = Manager

--- Create a job manager. opts.max_jobs limits concurrency.
function M.manager(opts)
  opts = opts or {}
  return setmetatable({
    max_jobs = math.max(1, opts.max_jobs or 1),
    running = {},
    stats = { started = 0, completed = 0, failed = 0, cancelled = 0, polls = 0 },
  }, Manager)
end

function Manager:slots()
  return math.max(0, self.max_jobs - #self.running)
end

--- Start a job if a slot is free. Returns the job or nil when full.
function Manager:start(command, opts)
  if #self.running >= self.max_jobs then return nil, "full" end
  local job = M.spawn(command, opts)
  if not job then return nil, "spawn failed" end
  self.running[#self.running + 1] = job
  self.stats.started = self.stats.started + 1
  return job
end

--- Poll every running job; completed ones are removed (and on_complete runs).
function Manager:poll()
  local still = {}
  for _, job in ipairs(self.running) do
    local state, code = job:poll()
    if state == "exited" then
      self.stats.completed = self.stats.completed + 1
      if code ~= 0 then self.stats.failed = self.stats.failed + 1 end
      if job.on_complete then job.on_complete(job, code) end
    else
      still[#still + 1] = job
    end
  end
  self.running = still
  self.stats.polls = self.stats.polls + 1
  return #still
end

function Manager:cancel_all()
  for _, job in ipairs(self.running) do
    job:cancel()
    self.stats.cancelled = self.stats.cancelled + 1
  end
end

--- Poll until every job finished. Returns the stats table.
function Manager:wait(interval)
  interval = interval or 0.02
  while #self.running > 0 do
    self:poll()
    if #self.running > 0 then M.sleep(interval) end
  end
  return self.stats
end

return M
