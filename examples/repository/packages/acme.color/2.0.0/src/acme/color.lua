-- acme.color 2.0.0: a major version with a deliberately different shape.
-- ansi() now returns { code = <string> }; consumers of 1.x must adapt.
local M = { version = "2.0.0" }

local NAMED = {
  red = 31, green = 32, yellow = 33, blue = 34, magenta = 35, cyan = 36,
}

function M.ansi(color)
  if type(color) == "number" then return { code = "\27[38;5;" .. color .. "m" } end
  local code = NAMED[color]
  if not code then return { code = "" } end
  return { code = "\27[" .. code .. "m" }
end

function M.mix(a, b, weight)
  weight = math.max(0, math.min(1, weight or 0.5))
  return math.floor(a * (1 - weight) + b * weight + 0.5)
end

function M.names()
  local names = {}
  for name in pairs(NAMED) do names[#names + 1] = name end
  table.sort(names)
  return names
end

return M
