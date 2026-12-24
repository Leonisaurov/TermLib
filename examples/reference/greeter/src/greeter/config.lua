local M = {}

function M.parse(text)
  local out = {}
  for raw in tostring(text or ""):gmatch("[^\n]+") do
    local line = raw:gsub("#.*$", "")
    local key, value = line:match("^%s*([%w_%-]+)%s*=%s*(.-)%s*$")
    if key then out[key] = value end
  end
  return out
end

function M.load(path)
  local f = assert(io.open(path, "rb"), "cannot read config: " .. tostring(path))
  local text = f:read("*a")
  f:close()
  return M.parse(text)
end

return M
