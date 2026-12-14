-- acme.color: tiny pure-Lua color helpers (no dependencies).
local M = {}

local NAMED = {
  red = 31, green = 32, yellow = 33, blue = 34, magenta = 35, cyan = 36,
}

--- ANSI escape for a named color or a 256-color index.
function M.ansi(color)
  if type(color) == "number" then return "\27[38;5;" .. color .. "m" end
  local code = NAMED[color]
  if not code then return "" end
  return "\27[" .. code .. "m"
end

--- Blend two 0-255 channels (integer arithmetic, no bit library needed).
function M.mix(a, b, weight)
  weight = math.max(0, math.min(1, weight or 0.5))
  return math.floor(a * (1 - weight) + b * weight + 0.5)
end

return M
