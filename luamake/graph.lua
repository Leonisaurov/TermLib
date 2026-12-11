-- luamake: dependency graph ordering.

local M = {}

--- Topological order of targets (dependencies first).
-- Errors with the full path when a cycle is found.
function M.sort(targets, target_map)
  local out, state = {}, {}
  local function visit(target, stack)
    local st = state[target.name]
    if st == "done" then return end
    if st == "visiting" then
      local cycle = {}
      local started = false
      for _, name in ipairs(stack) do
        if name == target.name then started = true end
        if started then cycle[#cycle + 1] = name end
      end
      cycle[#cycle + 1] = target.name
      error("dependency cycle: " .. table.concat(cycle, " -> "), 0)
    end
    state[target.name] = "visiting"
    stack[#stack + 1] = target.name
    for _, dep in ipairs(target.deps) do
      visit(target_map[dep], stack)
    end
    stack[#stack] = nil
    state[target.name] = "done"
    out[#out + 1] = target
  end
  for _, target in ipairs(targets) do visit(target, {}) end
  return out
end

--- Every dependency of the given targets, in build order.
function M.closure(targets, target_map)
  local seen, wanted = {}, {}
  local function visit(target)
    if seen[target.name] then return end
    seen[target.name] = true
    for _, dep in ipairs(target.deps) do visit(target_map[dep]) end
    wanted[#wanted + 1] = target
  end
  for _, target in ipairs(targets) do visit(target) end
  return wanted
end

return M
