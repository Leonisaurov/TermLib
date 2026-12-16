-- acme.archive: installed from a tar.gz served by the repository.
local M = { version = "1.0.0" }

function M.sum(list)
  local total = 0
  for _, value in ipairs(list) do total = total + value end
  return total
end

return M
