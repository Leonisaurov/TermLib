-- luamake: advisory project lock.
-- Prevents two luamake builds from writing the same outputs/cache at once.
-- Stale locks (dead pid) are reclaimed automatically.

local util = require("luamake.util")

local M = {}

local function process_alive(pid)
  if not pid then return false end
  return util.exec("kill -0 " .. pid .. " 2>/dev/null")
end

--- Acquire the project lock. Returns a release function.
function M.acquire(project)
  local path = project:path(".luamake/lock")
  util.mkdir_p(util.dirname(path))
  local existing = util.read_file(path)
  if existing then
    local pid = tonumber(existing:match("(%d+)"))
    if process_alive(pid) then
      error("another luamake process is running in this project (pid "
        .. tostring(pid) .. "); remove " .. path .. " if it is stale", 0)
    end
  end
  local pid = (util.exec_capture("echo $PPID") or ""):gsub("%s", "")
  util.write_file_atomic(path, tostring(pid) .. "\n")
  local released = false
  return function()
    if released then return end
    released = true
    local current = util.read_file(path)
    if current and current:match("^" .. tostring(pid)) then
      os.remove(path)
    end
  end
end

return M
