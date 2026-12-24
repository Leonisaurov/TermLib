-- luamake: advisory lock.
-- Prevents two luamake processes from writing the same outputs/cache at once.
-- The lock is a directory (mkdir is atomic, portable in pure Lua) holding the
-- owner pid.
--
-- Stale locks (dead pid) are reclaimed under a second lock (the ".reclaim"
-- sibling): the reclaimer removes the stale lock and takes it in the same
-- critical section, so no process can ever remove a fresh lock it does not
-- own. A crashed reclaimer is cleaned up on a best-effort basis.
--
-- It is advisory: a process that ignores it can still write. It exists to
-- make concurrent builds deterministic, not to sandbox anything.
--
-- Residual limitation (documented, not hidden): reclaiming a crashed
-- reclaimer is best effort; without an atomic compare-and-swap in pure Lua a
-- two-reclaimer race cannot be fully excluded. The pid re-check before the
-- removal makes it very unlikely and it was not reproduced under stress.

local util = require("luamake.util")

local M = {}

local function process_alive(pid)
  if not pid then return false end
  -- kill -0 fails with EPERM for another user's live process, which would
  -- make a live lock look stale. On Linux /proc/<pid> exists regardless of
  -- the owner, so it is the honest check; elsewhere the old probe is kept
  -- (and the "same user" assumption is documented).
  --
  -- A zombie is dead for locking purposes: it exists in /proc until its
  -- parent reaps it, but it can never release or use the lock. Containers
  -- whose PID 1 does not reap orphans would otherwise hold a lock forever.
  if util.is_dir("/proc") then
    local stat = util.read_file("/proc/" .. pid .. "/stat")
    if not stat then return false end
    local fields = stat:match("%)%s+(.*)$") -- comm may contain spaces/parens
    return not (fields and fields:sub(1, 1) == "Z")
  end
  return util.exec("kill -0 " .. pid .. " 2>/dev/null")
end

local function holder(path)
  local data = util.read_file(util.join(path, "pid"))
  return data and tonumber(data:match("(%d+)")) or nil
end

local function self_pid()
  -- Linux /proc avoids spawning a shell just to read our parent pid.
  local stat = util.read_file("/proc/self/stat")
  if stat then
    local rest = stat:match("%)%s+(.*)$")
    if rest then
      local fields = {}
      for word in rest:gmatch("%S+") do fields[#fields + 1] = word end
      -- rest starts at field 3 (state); ppid is field 4.
      if fields[2] then return fields[2] end
    end
  end
  return (util.exec_capture("echo $PPID") or ""):gsub("%s", "")
end

--- Acquire a lock at an arbitrary path. Returns a release function.
-- opts.timeout (seconds, default 0) waits for a live holder to release;
-- a lock whose pid is dead is reclaimed immediately.
function M.acquire_path(path, opts)
  opts = opts or {}
  local deadline = os.time() + (opts.timeout or 0)
  local pid_text = self_pid()
  local pid = tonumber(pid_text)
  util.mkdir_p(util.dirname(path))

  local function expired() return os.time() >= deadline end
  local function fail()
    error("lock is held by another luamake process: " .. path
      .. " (remove it if it is stale)", 0)
  end
  local function create(dir)
    if not util.exec("mkdir " .. util.shell_quote(dir) .. " 2>/dev/null") then return false end
    util.write_file(util.join(dir, "pid"), tostring(pid) .. "\n")
    return true
  end
  local function drop(dir)
    if holder(dir) == pid then
      os.remove(util.join(dir, "pid"))
      os.execute("rmdir " .. util.shell_quote(dir) .. " 2>/dev/null")
    end
  end
  local function release()
    local released = false
    return function()
      if released then return end
      released = true
      drop(path)
    end
  end

  local missing_since
  while true do
    if create(path) then return release() end
    local owner = holder(path)
    if not owner then
      -- The owner may be between mkdir and writing its pid: wait a moment
      -- before treating the lock as abandoned.
      missing_since = missing_since or os.time()
      owner = (os.time() - missing_since >= 1) and "abandoned" or nil
    else
      missing_since = nil
    end
    if owner and (owner == "abandoned" or not process_alive(owner)) then
      local reclaim = path .. ".reclaim"
      if create(reclaim) then
        local current = holder(path)
        local still_stale = (owner == "abandoned" and current == nil)
          or (current == owner and not process_alive(current))
        if still_stale then
          util.remove_all(path, util.dirname(path))
          create(path)
        end
        drop(reclaim)
        if holder(path) == pid then return release() end
      else
        local reclaimer = holder(reclaim)
        if reclaimer and not process_alive(reclaimer) then
          -- Crashed reclaimer: clean it (best effort, documented).
          util.remove_all(reclaim, util.dirname(reclaim))
        end
      end
    end
    -- The deadline applies to every branch, including reclaim attempts.
    if expired() then fail() end
    os.execute("sleep 0.05")
  end
end

--- Acquire the project lock. Returns a release function.
function M.acquire(project)
  return M.acquire_path(project:path(".luamake/lock"))
end

return M
