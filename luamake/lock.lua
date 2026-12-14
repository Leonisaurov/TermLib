-- luamake: advisory lock.
-- Prevents two luamake processes from writing the same outputs/cache at once.
-- The lock is a directory (mkdir is atomic, portable in pure Lua) holding the
-- owner pid; stale locks (dead pid) are reclaimed automatically.
--
-- It is advisory: a process that ignores it can still write. It exists to
-- make concurrent builds deterministic, not to sandbox anything.

local util = require("luamake.util")

local M = {}

local function process_alive(pid)
  if not pid then return false end
  return util.exec("kill -0 " .. pid .. " 2>/dev/null")
end

local function holder(path)
  local data = util.read_file(util.join(path, "pid"))
  return data and tonumber(data:match("(%d+)")) or nil
end

local function self_pid()
  return (util.exec_capture("echo $PPID") or ""):gsub("%s", "")
end

--- Acquire a lock at an arbitrary path. Returns a release function.
-- opts.timeout (seconds, default 0) waits for a live holder to release;
-- a lock whose pid is dead is reclaimed immediately.
function M.acquire_path(path, opts)
  opts = opts or {}
  local deadline = os.time() + (opts.timeout or 0)
  local pid = self_pid()
  util.mkdir_p(util.dirname(path))
  while true do
    -- mkdir succeeds for exactly one process
    if util.exec("mkdir " .. util.shell_quote(path) .. " 2>/dev/null") then
      util.write_file(util.join(path, "pid"), tostring(pid) .. "\n")
      local released = false
      return function()
        if released then return end
        released = true
        if holder(path) == tonumber(pid) then
          os.remove(util.join(path, "pid"))
          os.execute("rmdir " .. util.shell_quote(path) .. " 2>/dev/null")
        end
      end
    end
    local owner = holder(path)
    if owner and not process_alive(owner) then
      -- Reclaim a stale lock by renaming it first: only one process can win
      -- the rename, so nobody removes a lock a peer just acquired.
      local stale = path .. ".stale-" .. pid
      if util.exec("mv " .. util.shell_quote(path) .. " " .. util.shell_quote(stale) .. " 2>/dev/null") then
        util.remove_all(stale, util.dirname(path))
      end
    elseif os.time() >= deadline then
      error("lock is held by another luamake process: " .. path
        .. " (remove it if it is stale)", 0)
    else
      os.execute("sleep 0.05")
    end
  end
end

--- Acquire the project lock. Returns a release function.
function M.acquire(project)
  return M.acquire_path(project:path(".luamake/lock"))
end

return M
