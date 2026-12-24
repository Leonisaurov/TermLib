-- Direct AArch64 backend facade.
local emit = require("luanc.backend.arm64.emit")

local M = {}
M.emit = emit.emit
function M.compile(lowered, opts)
  return { stage = "jit", blob = emit.emit(lowered, opts), ir = lowered }
end
return M
