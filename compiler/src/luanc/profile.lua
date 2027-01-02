-- Phase timing for the Native Dynamic measurement campaign.
--
-- Enabled by LUANC_DYNPROFILE: every phase appends one line to that file,
-- in the same format as the loader's own records (luanc_rt.c):
--   dyn  phase=<name> us=<microseconds> ...   (the loader, wall time)
--   front phase=<name> us=<microseconds>      (the compiler, CPU time)
-- The compiler's time is CPU time (os.clock): its phases are CPU-bound.
-- The C compiler subprocess is timed separately by build.lua, in wall
-- time, because its cost is not CPU time of this process.
--
-- The path is read at require time; the loader sets the variable before
-- starting the compiler.

local M = {}

local path = os.getenv("LUANC_DYNPROFILE")
local handle

function M.enabled()
  return path ~= nil and path ~= ""
end

function M.now()
  return os.clock()
end

function M.record(phase, seconds)
  if path == nil or path == "" then return end
  local f = handle
  if not f then
    f = io.open(path, "a")
    if not f then return end
    handle = f
  end
  -- One open handle per host process: opening/closing per phase distorted
  -- the measured compiler cost.
  f:write(string.format("front phase=%s us=%.0f\n", phase, (seconds or 0) * 1e6))
end

-- C-backend timing wraps a subprocess that appends its wall-time line to
-- the same profile file. Flush buffered Lua records before that append so
-- the two writers cannot interleave or overwrite one another's line.
function M.flush()
  if handle then handle:flush() end
end

-- Runs f(...) and records its time under `phase`; returns its results.
function M.span(phase, f, ...)
  if not M.enabled() then return f(...) end
  local t = M.now()
  local a, b, c = f(...)
  M.record(phase, M.now() - t)
  return a, b, c
end

return M
