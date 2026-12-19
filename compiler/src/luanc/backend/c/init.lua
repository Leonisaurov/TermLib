-- Facade of the C backend: emit C and, when requested, build the executable.
local emit = require("luanc.backend.c.emit")
local build = require("luanc.backend.c.build")

local M = {}

function M.compile(lowered, opts)
  if opts.emit == "c" then
    local code = emit.emit(lowered, opts)
    return { stage = "c", code = code, ir = lowered }
  end
  local units = emit.units(lowered, opts)
  local result
  if #units > 1 then
    -- separate compilation: one cached object per module
    result = build.build_units(units, opts)
  else
    result = build.build(units[1].code, opts)
  end
  result.ir = lowered
  return result
end

return M
