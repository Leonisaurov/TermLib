local M = {}

function M.line(task, index)
  return string.format("%s %3d. %s", task.done and "[x]" or "[ ]", index, task.text)
end

function M.summary(tasks)
  local done = 0
  for _, task in ipairs(tasks) do
    if task.done then done = done + 1 end
  end
  return string.format("%d tasks, %d done, %d open", #tasks, done, #tasks - done)
end

return M
