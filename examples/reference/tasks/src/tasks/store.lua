-- Task persistence and model operations (pure Lua, no I/O beyond load/save).
-- File format: one task per line as "[ ] text" or "[x] text".
local M = {}

local function trim(s)
  return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.parse(text)
  local tasks = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local mark, item = line:match("^%[(.)%]%s*(.-)%s*$")
    if (mark == " " or mark == "x" or mark == "X") and item ~= "" then
      tasks[#tasks + 1] = { text = item, done = mark ~= " " }
    end
  end
  return tasks
end

function M.serialize(tasks)
  local lines = {}
  for _, task in ipairs(tasks or {}) do
    lines[#lines + 1] = (task.done and "[x] " or "[ ] ") .. task.text
  end
  return #lines > 0 and (table.concat(lines, "\n") .. "\n") or ""
end

function M.add(tasks, text)
  text = trim(text):gsub("[\r\n]", " ")
  if text == "" then return nil, "task text is empty" end
  local task = { text = text, done = false }
  tasks[#tasks + 1] = task
  return task
end

function M.toggle(tasks, index)
  local task = tasks[index]
  if not task then return nil end
  task.done = not task.done
  return task
end

function M.remove(tasks, index)
  if not tasks[index] then return nil end
  return table.remove(tasks, index)
end

--- Indices of tasks matching a case-insensitive substring (empty = all).
function M.visible(tasks, query)
  local out = {}
  query = (query or ""):lower()
  for index, task in ipairs(tasks) do
    if query == "" or task.text:lower():find(query, 1, true) then
      out[#out + 1] = index
    end
  end
  return out
end

function M.load(path)
  local file = io.open(path, "rb")
  if not file then return {} end
  local text = file:read("*a") or ""
  file:close()
  return M.parse(text)
end

function M.save(path, tasks)
  local tmp = path .. ".tmp"
  local file, err = io.open(tmp, "wb")
  if not file then return nil, err end
  file:write(M.serialize(tasks))
  file:close()
  local ok, rename_err = os.rename(tmp, path)
  if not ok then
    os.remove(tmp)
    return nil, rename_err
  end
  return true
end

return M
