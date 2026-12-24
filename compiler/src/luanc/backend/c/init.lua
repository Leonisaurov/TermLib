-- Facade of the C backend: emit C and, when requested, build the executable.
local emit = require("luanc.backend.c.emit")
local build = require("luanc.backend.c.build")

local M = {}

function M.compile(lowered, opts)
  if opts.emit == "c" then
    local code = emit.emit(lowered, opts)
    return { stage = "c", code = code, ir = lowered }
  end
  if opts.emit == "dynamic" then
    opts.dynamic = true
    opts.shared = true
  end
  local units = emit.units(lowered, opts)
  local result
  if #units > 1 or opts.dynamic or opts.interop or opts.cache or opts.cache_objects then
    -- separate compilation: one cached object per module (and the shared
    -- object of a Native Dynamic module; with the cache enabled the runtime
    -- objects are reused across invocations); native modules always take
    -- this path because they add SDK, glue and module objects
    result = build.build_units(units, opts)
  else
    -- one cc invocation for the whole program: the fastest cold build
    result = build.build(units[1].code, opts)
  end
  result.ir = lowered
  return result
end

return M
