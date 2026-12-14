-- acme.color 1.1.0: the 1.x API plus names().
local M = { version = "1.1.0" }

local NAMED = {
  red = 31, green = 32, yellow = 33, blue = 34, magenta = 35, cyan = 36,
}

function M.ansi(color)
  if type(color) == "number" then return "\27[38;5;" .. color .. "m" end
  local code = NAMED[color]
  if not code then return "" end
  return "\27[" .. code .. "m"
end

function M.mix(a, b, weight)
  weight = math.max(0, math.min(1, weight or 0.5))
  return math.floor(a * (1 - weight) + b * weight + 0.5)
end

--- Sorted list of the named colors (new in 1.1.0).
function M.names()
  local names = {}
  for name in pairs(NAMED) do names[#names + 1] = name end
  table.sort(names)
  return names
end

return M
