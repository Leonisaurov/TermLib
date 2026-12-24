-- Shared pure-Lua process / job engine (POSIX).
--
-- Launches a command through the shell in the background, redirecting output
-- to files, so Lua can poll state without blocking:
--   * exit status   : wrapper subshell writes $? to a temp file, published by
--                     an atomic rename; only a complete integer is accepted
--   * stdout/stderr : captured progressively by reading the files by offset,
--                     bounded by max_output_bytes
--   * cancellation  : SIGTERM to the process group (setsid), escalating to
--                     SIGKILL after a grace period in poll()
--   * timeouts      : poll-count based deadline (no monotonic clock in Lua)
--
-- Guarantees that depend on POSIX: the shell, background jobs, `kill`,
-- `sleep`, `mktemp`, `setsid` (when available), /proc for pid identity.
-- What is NOT guaranteed: signals cannot be installed or handled from pure
-- Lua; descendants that deliberately leave the session/process group are
-- outside the cancellation guarantee; without /proc, pid-reuse protection
-- degrades. Those limits are real and documented instead of papered over.
--
-- Used by luamake (build scheduling) and TermLib Studio (asynchronous builds).

local M = {}

local counter = 0
-- One private temporary directory is created per process and jobs keep their
-- files in it with unique prefixes. Cleanup removes the job's files with
-- os.remove (no shell) and removes the shared directory only when the last
-- live job is cleaned up. This replaces one mktemp + one rm -rf shell per
-- spawned process, which dominates small builds and Studio polls.
local temp_base = nil
local job_seq = 0
local active_jobs = 0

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

local function ensure_temp_base()
  if temp_base then return temp_base end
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
  temp_base = dir
  return dir
end

--- Kernel facts about a pid: identity (pid + start time, prevents killing a
--- reused pid) and process-group id. nil when /proc is unavailable or the
--- process is gone.
local function read_proc_info(pid)
  if not pid then return nil end
  local data = read_file("/proc/" .. tostring(pid) .. "/stat")
  if not data then return nil end
  -- The comm field may contain spaces and parentheses: parse after the last ')'.
  local rest = data:match("%)%s*(.*)$")
  if not rest then return nil end
  local fields = {}
  for word in rest:gmatch("%S+") do fields[#fields + 1] = word end
  -- rest starts at field 3 (state); pgrp is field 5, starttime field 22.
  local pgrp = tonumber(fields[3])
  local starttime = fields[20]
  return {
    identity = tostring(pid) .. ":" .. tostring(starttime or "?") .. ":" .. tostring(fields[1] or "?"),
    pgid = pgrp,
  }
end
M.read_proc_info = read_proc_info

local function read_identity(pid)
  local info = read_proc_info(pid)
  return info and info.identity or nil
end
M.read_identity = read_identity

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
  local base = ensure_temp_base()
  job_seq = job_seq + 1
  local prefix_path = base .. "/j" .. tostring(job_seq)
  active_jobs = active_jobs + 1
  local job = setmetatable({
    dir = base,
    job_id = job_seq,
    command = command,
    stdout_path = prefix_path .. ".stdout",
    stderr_path = prefix_path .. ".stderr",
    status_path = prefix_path .. ".status",
    pid_path = prefix_path .. ".pid",
    stdout_offset = 0,
    stderr_offset = 0,
    stdout_chunks = {},
    stderr_chunks = {},
    state = "running",
    exit_code = nil,
    cancelled = false,
    timeout_ms = opts.timeout_ms,
    max_output_bytes = opts.max_output_bytes or (4 * 1024 * 1024),
  }, Job)

  local prefix = ""
  if opts.env then
    local keys = {}
    for k in pairs(opts.env) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
      prefix = prefix .. k .. "=" .. quote(opts.env[k]) .. " "
    end
  end

  -- The wrapper writes its own pid: with setsid the `$!` of the launching
  -- shell is not necessarily the session leader (setsid(1) forks when it is
  -- already a group leader), so relying on it made group cancellation racy.
  -- The working directory is changed inside the wrapper: a failing `cd`
  -- must still publish a status, otherwise wait() would poll forever.
  local cwd_guard = ""
  if opts.cwd then
    cwd_guard = string.format(
      "cd %s || { echo 1 > %s; mv %s %s; exit 1; }; ",
      quote(opts.cwd),
      quote(job.status_path .. ".tmp"),
      quote(job.status_path .. ".tmp"), quote(job.status_path))
  end
  local wrapper = string.format("echo $$ > %s; %s(%s); echo $? > %s; mv %s %s",
    quote(job.pid_path), cwd_guard, command,
    quote(job.status_path .. ".tmp"),
    quote(job.status_path .. ".tmp"), quote(job.status_path))
  local cmd
  if setsid_available() then
    -- New session + process group: cancellation can signal the whole tree
    -- with kill -- -pid. Descendants that deliberately leave the group are
    -- outside this guarantee (documented).
    cmd = string.format(
      "%ssetsid sh -c %s > %s 2> %s < /dev/null &",
      prefix, quote(wrapper), quote(job.stdout_path), quote(job.stderr_path))
  else
    cmd = string.format(
      "%s%s > %s 2> %s < /dev/null &",
      prefix, wrapper, quote(job.stdout_path), quote(job.stderr_path))
  end
  os.execute(cmd)
  return job
end

--- PID of the background shell, if available.
function Job:pid()
  local data = read_file(self.pid_path)
  if not data then return nil end
  return tonumber(data:match("%d+"))
end

--- Read new stdout/stderr bytes since the last call (bounded by
--- max_output_bytes across both streams).
function Job:read_output()
  local function drain(path, offset, chunks)
    local f = io.open(path, "rb")
    if not f then return offset end
    f:seek("set", offset)
    local data = f:read("*a") or ""
    f:close()
    local consumed = #data
    if consumed > 0 then
      local remaining = self.max_output_bytes - (self.output_bytes or 0)
      if remaining > 0 then
        local kept = data:sub(1, remaining)
        chunks[#chunks + 1] = kept
        self.output_bytes = (self.output_bytes or 0) + #kept
        if #kept < consumed then self.truncated = true end
      else
        self.truncated = true
      end
      if self.truncated and not self.truncation_noted then
        self.truncation_noted = true
        chunks[#chunks + 1] = "\n[output truncated]\n"
      end
    end
    return offset + consumed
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

--- Exit code from a status file, or nil while the writer has not finished.
--- The wrapper publishes the file with an atomic rename, but a reader on an
-- exotic filesystem can still observe a partial number: only a complete
--- integer is an exit status.
function M.parse_status(text)
  if not text then return nil end
  if not text:match("^%s*%-?%d+%s*$") then return nil end
  return tonumber(text:match("%-?%d+"))
end

--- Non-blocking state check: returns "running" or "exited", exit code.
function Job:poll()
  if self.state == "exited" then return self.state, self.exit_code end
  -- Check the published status first: a job that already finished needs no
  -- /proc read or identity lookup. Identity is loaded lazily while running,
  -- and _signal reads fresh /proc data before signalling.
  local status = read_file(self.status_path)
  local code = M.parse_status(status)
  if code ~= nil then
    self.exit_code = code
    self.state = "exited"
    self:read_output() -- final bytes
  elseif self.cancelled then
    -- The status file may never appear when the shell is killed. Escalate
    -- SIGTERM to SIGKILL after a grace period, then synthesize a status.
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
    if not self.identity then
      local pid = self:pid()
      local info = read_proc_info(pid)
      if info then
        self.identity = info.identity
        -- Only signal the group when the job is its leader: killing -pid
        -- otherwise would target an unrelated group.
        self.pgid = info.pgid == pid
      end
    end
    self:read_output()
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
  if self.state == "exited" then return end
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

--- Wait for completion. Returns exit code, or nil, "timeout".
-- Time is measured in poll intervals (Lua has no monotonic clock).
function Job:wait(opts)
  opts = opts or {}
  local interval = opts.interval or 0.02
  local timeout_ms = opts.timeout_ms or self.timeout_ms
  local max_polls = timeout_ms and math.max(1, math.floor(timeout_ms / (interval * 1000))) or nil
  local polls = 0
  local delay = 0.005 -- start tight, back off to the requested interval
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
    M.sleep(delay)
    delay = math.min(interval, delay * 1.5)
    polls = polls + 1
  end
end

function Job:cleanup()
  if self.cleaned then return end
  self.cleaned = true
  os.remove(self.stdout_path)
  os.remove(self.stderr_path)
  os.remove(self.status_path)
  os.remove(self.status_path .. ".tmp")
  os.remove(self.pid_path)
  active_jobs = math.max(0, active_jobs - 1)
  if active_jobs == 0 and temp_base == self.dir then
    -- Only one shell call per process lifetime, not one per job.
    os.execute("rmdir " .. quote(self.dir) .. " 2>/dev/null")
    temp_base = nil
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
      job:cleanup()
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
