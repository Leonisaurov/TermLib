-- Facade of the C backend: emit C and, when requested, build the executable.
local emit = require("luanc.backend.c.emit")
local build = require("luanc.backend.c.build")

local M = {}

function M.compile(lowered, opts)
  local code = emit.emit(lowered, opts)
  if opts.emit == "c" then
    return { stage = "c", code = code, ir = lowered }
  end
  local result = build.build(code, opts)
  result.ir = lowered
  return result
end

return M
