-- TermLib: asynchronous services.
--
-- A cooperative job service for work that must not freeze the UI: external
-- commands run in the background through the shell, with their output
-- redirected to files, so the application loop can poll their state without
-- blocking. The event loop drives poll() through a repeating timer when a
-- Jobs service is created with an app; without an app the caller polls.
--
--   local jobs = require("termlib.async").new{ app = app }
--   local job = jobs:run("sqlite3 db.sqlite 'select 1'", {
--     on_output = function(job) label:set_text(job:stdout()) end,
--     on_done = function(job, code) ... end,
--   })
--   job:cancel()
--
-- Guarantees that depend on POSIX: the shell, background jobs, `kill`,
-- `sleep`, `mktemp`, `setsid` (when available) and /proc for pid identity.
-- What is NOT guaranteed: signals cannot be installed or handled from pure
-- Lua, and descendants that deliberately leave the session/process group are
-- outside the cancellation guarantee. Without /proc, pid-reuse protection
-- degrades to a bare pid. These limits are documented, not papered over.

local M = {}

local counter = 0

--- Quote a string for the POSIX shell.
function M.quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

local function rm_tree(path)
  -- Only ever remove a directory this module created: a known prefix under
  -- the temporary root, never an arbitrary path.
  if type(path) ~= "string" or not path:find("/termlib%-job%-") then return end
  os.execute("rm -rf " .. M.quote(path))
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
    dir = (os.getenv("TMPDIR") or "/tmp") .. "/termlib-job-"
      .. tostring(os.time()) .. "-" .. counter
    os.execute("mkdir -p " .. M.quote(dir))
  end
  return dir
end

--- Sleep for the given number of seconds (POSIX `sleep`).
function M.sleep(seconds)
  os.execute("sleep " .. tostring(seconds))
end

--- Kernel facts about a pid: identity (pid + start time, so a reused pid is
-- detected) and process-group id. nil when /proc is unavailable or gone.
local function read_proc_info(pid)
  if not pid then return nil end
  local data = read_file("/proc/" .. tostring(pid) .. "/stat")
  if not data then return nil end
  local rest = data:match("%)%s*(.*)$") -- comm may contain spaces/parens
  if not rest then return nil end
  local fields = {}
  for word in rest:gmatch("%S+") do fields[#fields + 1] = word end
  -- rest starts at field 3 (state): pgrp is field 5, starttime field 22.
  return {
    identity = tostring(pid) .. ":" .. tostring(fields[20] or "?") .. ":" .. tostring(fields[1] or "?"),
    pgid = tonumber(fields[3]),
  }
end
M.read_proc_info = read_proc_info

local has_setsid
local function setsid_available()
  if has_setsid == nil then
    local pipe = io.popen("command -v setsid 2>/dev/null")
    local out = pipe and pipe:read("*l")
    if pipe then pipe:close() end
    has_setsid = out ~= nil and out ~= ""
  end
  return has_setsid
end

--- Parse a status file: only a complete integer is an exit status.
function M.parse_status(text)
  if not text or not text:match("^%s*%-?%d+%s*$") then return nil end
  return tonumber(text:match("%-?%d+"))
end

-- ---------------------------------------------------------------------------
-- Job
-- ---------------------------------------------------------------------------

local Job = {}
Job.__index = Job
M.Job = Job

--- Launch a command in the background. opts: cwd, env (table),
-- max_output_bytes, timeout_ms, interval_ms (poll accounting).
-- Returns a job or nil, error.
function M.spawn(command, opts)
  opts = opts or {}
  local dir = make_temp_dir()
  if not dir then return nil, "cannot create a temporary directory" end
  local job = setmetatable({
    dir = dir,
    command = command,
    interval_ms = opts.interval_ms or 100,
    stdout_path = dir .. "/stdout",
    stderr_path = dir .. "/stderr",
    status_path = dir .. "/status",
    pid_path = dir .. "/pid",
    stdout_offset = 0,
    stderr_offset = 0,
    stdout_chunks = {},
    stderr_chunks = {},
    output_bytes = 0,
    state = "running",
    exit_code = nil,
    cancelled = false,
    timeout_ms = opts.timeout_ms,
    max_output_bytes = opts.max_output_bytes or (4 * 1024 * 1024),
    on_output = opts.on_output,
    on_done = opts.on_done,
  }, Job)

  local prefix = ""
  if opts.env then
    local keys = {}
    for k in pairs(opts.env) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      prefix = prefix .. k .. "=" .. M.quote(opts.env[k]) .. " "
    end
  end

  -- The wrapper writes its own pid: with setsid the launching shell's `$!`
  -- is not necessarily the session leader. A failing `cd` must still publish
  -- a status, otherwise wait() would poll forever.
  local cwd_guard = ""
  if opts.cwd then
    cwd_guard = string.format(
      "cd %s || { echo 1 > %s; mv %s %s; exit 1; }; ",
      M.quote(opts.cwd), M.quote(job.status_path .. ".tmp"),
      M.quote(job.status_path .. ".tmp"), M.quote(job.status_path))
  end
  local wrapper = string.format("echo $$ > %s; %s(%s); echo $? > %s; mv %s %s",
    M.quote(job.pid_path), cwd_guard, command,
    M.quote(job.status_path .. ".tmp"),
    M.quote(job.status_path .. ".tmp"), M.quote(job.status_path))
  local cmd
  if setsid_available() then
    cmd = string.format("%ssetsid sh -c %s > %s 2> %s < /dev/null &",
      prefix, M.quote(wrapper), M.quote(job.stdout_path), M.quote(job.stderr_path))
  else
    cmd = string.format("%s%s > %s 2> %s < /dev/null &",
      prefix, wrapper, M.quote(job.stdout_path), M.quote(job.stderr_path))
  end
  os.execute(cmd)
  return job
end

--- Pid of the background shell, when the wrapper has written it.
function Job:pid()
  local data = read_file(self.pid_path)
  if not data then return nil end
  return tonumber(data:match("%d+"))
end

local function drain(job, path, offset, chunks)
  local f = io.open(path, "rb")
  if not f then return offset, false end
  f:seek("set", offset)
  local data = f:read("*a") or ""
  f:close()
  local consumed = #data
  local fresh = ""
  if consumed > 0 then
    local remaining = job.max_output_bytes - job.output_bytes
    if remaining > 0 then
      local kept = data:sub(1, remaining)
      chunks[#chunks + 1] = kept
      fresh = kept
      job.output_bytes = job.output_bytes + #kept
      if #kept < consumed then job.truncated = true end
    else
      job.truncated = true
    end
    if job.truncated and not job.truncation_noted then
      job.truncation_noted = true
      chunks[#chunks + 1] = "\n[output truncated]\n"
    end
  end
  return offset + consumed, fresh ~= ""
end

--- Read new stdout/stderr bytes since the last call (bounded).
function Job:read_output()
  local new_out, got_out = drain(self, self.stdout_path, self.stdout_offset, self.stdout_chunks)
  self.stdout_offset = new_out
  local new_err, got_err = drain(self, self.stderr_path, self.stderr_offset, self.stderr_chunks)
  self.stderr_offset = new_err
  if (got_out or got_err) and self.on_output then
    self.on_output(self, self:stdout(), self:stderr())
    return true
  end
  return got_out or got_err
end

function Job:stdout() return table.concat(self.stdout_chunks) end
function Job:stderr() return table.concat(self.stderr_chunks) end

--- Non-blocking state check: returns "running" or "exited", exit code.
function Job:poll()
  if self.state == "exited" then return self.state, self.exit_code end
  self.polls = (self.polls or 0) + 1
  if not self.identity then
    local pid = self:pid()
    local info = read_proc_info(pid)
    if info then
      self.identity = info.identity
      -- Signal the group only when the job is its leader.
      self.pgid = info.pgid == pid
    end
  end
  local code = M.parse_status(read_file(self.status_path))
  if code ~= nil then
    self.exit_code = code
    self.state = "exited"
    self:read_output() -- final bytes
  elseif self.cancelled then
    -- The status file may never appear when the shell is killed: escalate
    -- TERM to KILL after a grace period, then synthesize a status.
    self.cancel_polls = (self.cancel_polls or 0) + 1
    if self.cancel_polls == 10 and not self.killed then
      self.killed = true
      self:_signal("KILL")
    end
    if self.cancel_polls >= 30 then
      self.state = "exited"
      self.exit_code = -15
      self.synthetic_exit = true
    end
  else
    if self.timeout_ms and self.polls * self.interval_ms >= self.timeout_ms then
      self.timed_out = true
      self:cancel()
    end
    self:read_output()
  end
  if self.state == "exited" and not self.done_notified then
    self.done_notified = true
    if self.on_done then self.on_done(self, self.exit_code) end
  end
  return self.state, self.exit_code
end

--- Signal the job's process group (or bare pid), refusing a reused pid.
function Job:_signal(signal)
  local pid = self:pid()
  if not pid or self.state == "exited" then return false end
  local info = read_proc_info(pid)
  if self.identity and info and info.identity ~= self.identity then
    return false -- the pid now belongs to an unrelated process
  end
  local target = tostring(pid)
  if self.pgid and info and info.pgid == pid then target = "-" .. target end
  os.execute("kill -" .. signal .. " " .. target .. " 2>/dev/null")
  return true
end

--- Best-effort cancellation: SIGTERM now, SIGKILL escalated by poll().
function Job:cancel()
  if self.state == "exited" or self.cancelled then return end
  self.cancelled = true
  self.cancel_polls = 0
  self:_signal("TERM")
end

function Job:kill()
  if self.state == "exited" then return end
  self.cancelled = true
  self.killed = true
  self:_signal("KILL")
end

--- Blocking wait (tests, scripts). Returns the exit code or nil, "timeout".
function Job:wait(opts)
  opts = opts or {}
  local interval = opts.interval or 0.02
  local polls = 0
  local max_polls = opts.max_polls
  local delay = 0.005
  while true do
    local state, code = self:poll()
    if state == "exited" then return code end
    if max_polls and polls >= max_polls then
      self:cancel()
      for _ = 1, 10 do
        M.sleep(interval)
        local s2, c2 = self:poll()
        if s2 == "exited" then return c2 end
      end
      self:kill()
      return nil, "timeout"
    end
    M.sleep(delay)
    delay = math.min(interval, delay * 1.5)
    polls = polls + 1
  end
end

--- Remove the job's temporary directory (idempotent).
function Job:cleanup()
  if not self.cleaned then
    self.cleaned = true
    rm_tree(self.dir)
  end
end

--- Wait, collect the output and remove the temporary files.
function Job:collect(opts)
  local code, err = self:wait(opts)
  self:read_output()
  local result = {
    code = code, error = err,
    stdout = self:stdout(), stderr = self:stderr(),
    cancelled = self.cancelled, truncated = self.truncated,
  }
  self:cleanup()
  return result
end

-- ---------------------------------------------------------------------------
-- Jobs: a pool driven by the application loop
-- ---------------------------------------------------------------------------

local Jobs = {}
Jobs.__index = Jobs
M.Jobs = Jobs

--- Create a job service. opts.app (optional) drives poll() with a timer;
-- opts.interval (ms), opts.max_jobs and opts.max_output_bytes are defaults
-- for every job.
function M.new(opts)
  opts = opts or {}
  local self = setmetatable({
    app = opts.app,
    interval = opts.interval or 100,
    max_jobs = math.max(1, opts.max_jobs or 4),
    max_output_bytes = opts.max_output_bytes,
    running = {},
    stats = { started = 0, completed = 0, failed = 0, cancelled = 0, polls = 0 },
  }, Jobs)
  if self.app then
    self.timer = self.app:every(self.interval, function() self:poll() end)
  end
  return self
end

function Jobs:slots()
  return math.max(0, self.max_jobs - #self.running)
end

--- Start a job when a slot is free. Returns the job or nil, reason.
function Jobs:run(command, opts)
  if #self.running >= self.max_jobs then return nil, "full" end
  opts = opts or {}
  opts.interval_ms = opts.interval_ms or self.interval
  if self.max_output_bytes and not opts.max_output_bytes then
    opts.max_output_bytes = self.max_output_bytes
  end
  local job = M.spawn(command, opts)
  if not job then return nil, "spawn failed" end
  self.running[#self.running + 1] = job
  self.stats.started = self.stats.started + 1
  return job
end

--- Poll every running job; finished ones leave the pool. Jobs started from a
-- completion callback stay in the pool (the running list is filtered, not
-- rebuilt from the iteration).
function Jobs:poll()
  local finished = {}
  for _, job in ipairs(self.running) do
    local state, code = job:poll()
    if state == "exited" then
      finished[#finished + 1] = job
      self.stats.completed = self.stats.completed + 1
      if code ~= 0 then self.stats.failed = self.stats.failed + 1 end
      if job.cancelled then self.stats.cancelled = self.stats.cancelled + 1 end
    end
  end
  if #finished > 0 then
    local done = {}
    for _, job in ipairs(finished) do done[job] = true end
    local still = {}
    for _, job in ipairs(self.running) do
      if not done[job] then still[#still + 1] = job end
    end
    self.running = still
    for _, job in ipairs(finished) do job:cleanup() end
  end
  self.stats.polls = self.stats.polls + 1
  return #self.running
end

function Jobs:cancel_all()
  for _, job in ipairs(self.running) do job:cancel() end
end

--- Cancel everything, drop the files and stop the timer (idempotent).
function Jobs:dispose()
  if self.disposed then return end
  self.disposed = true
  self:cancel_all()
  for _, job in ipairs(self.running) do
    job:kill()
    job:cleanup()
  end
  self.running = {}
  if self.app and self.timer then self.app:cancel(self.timer) end
  self.timer = nil
end

return M
