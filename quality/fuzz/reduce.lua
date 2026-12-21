-- Line-based delta debugging (ddmin approximation) for failing programs.
local M = {}

local function split(source)
  local lines = {}
  for line in (source .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  return lines
end

-- predicate(source) -> true when the failure of interest is still present.
function M.reduce(source, predicate, opts)
  opts = opts or {}
  local lines = split(source)
  local n = 2
  local calls = 0
  local max_calls = opts.max_calls or 200
  while #lines >= 2 and calls < max_calls do
    local chunk = math.ceil(#lines / n)
    local reduced = false
    local start = 1
    while start <= #lines do
      local candidate = {}
      for j = 1, #lines do
        if j < start or j >= start + chunk then candidate[#candidate + 1] = lines[j] end
      end
      if #candidate < #lines then
        calls = calls + 1
        if predicate(table.concat(candidate, "\n") .. "\n") then
          lines = candidate
          n = math.max(n - 1, 2)
          reduced = true
          break
        end
      end
      start = start + chunk
    end
    if not reduced then
      if n >= #lines then break end
      n = math.min(n * 2, #lines)
    end
  end
  return table.concat(lines, "\n") .. "\n", calls
end

return M
