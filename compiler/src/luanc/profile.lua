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

function M.enabled()
  return path ~= nil and path ~= ""
end

function M.now()
  return os.clock()
end

function M.record(phase, seconds)
  if not M.enabled() then return end
  local f = io.open(path, "a")
  if not f then return end
  f:write(string.format("front phase=%s us=%.0f\n", phase, (seconds or 0) * 1e6))
  f:close()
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
