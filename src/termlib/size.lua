-- TermLib: dimension specifications shared by layout containers.
-- A dimension is: a number of cells, a percentage ("50%" or { percent = 50 }),
-- "auto"/nil (use the preferred size) or a table { min = ..., max = ... }.

local M = {}

--- Resolve a dimension spec against the available space.
function M.resolve(spec, available, fallback)
  if spec == nil or spec == "auto" then return fallback end
  if type(spec) == "number" then
    return math.max(0, math.min(spec, available))
  end
  if type(spec) == "string" then
    local pct = spec:match("^(%d+%.?%d*)%%$")
    if pct then return math.floor(available * tonumber(pct) / 100 + 0.5) end
  end
  if type(spec) == "table" then
    if spec.percent then
      return math.floor(available * spec.percent / 100 + 0.5)
    end
    if spec.value then return M.resolve(spec.value, available, fallback) end
    if spec.cells then return math.max(0, math.min(spec.cells, available)) end
  end
  return fallback
end

--- Clamp value between resolved min and max specs.
function M.clamp(value, min_spec, max_spec, available)
  local min = min_spec ~= nil and M.resolve(min_spec, available, nil) or nil
  local max = max_spec ~= nil and M.resolve(max_spec, available, nil) or nil
  if min and value < min then value = min end
  if max and value > max then value = max end
  return math.max(0, math.min(value, available))
end

--- True for specs that need the available space (percent or fr).
function M.is_relative(spec)
  if type(spec) == "string" then
    return spec:match("^%d+%.?%d*%%$") ~= nil or spec == "fr"
  end
  return type(spec) == "table" and (spec.percent ~= nil or spec.fr ~= nil)
end

return M
