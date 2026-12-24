local M = {}

function M.line(prefix, name, punctuation)
  name = tostring(name or "world")
  name = name:gsub("^%s+", ""):gsub("%s+$", "")
  if name == "" then name = "world" end
  return prefix .. ", " .. name .. tostring(punctuation or "!")
end

return M
