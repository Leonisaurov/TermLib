-- Tasks: a small TermLib + LuaMake reference application.
--
--   tasks [--file PATH] --list
--   tasks [--file PATH] --add "text"
--   tasks [--file PATH] --done N
--   tasks [--file PATH] --remove N
--   tasks [--file PATH]            (interactive TermLib TUI)
--
-- TASKS_FILE overrides the default .tasks.txt path.
local here = ((arg and arg[0]) or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/src/?.lua;" .. here .. "/src/?/init.lua;" .. package.path
local termlib_src = os.getenv("TERMLIB_SRC")
if termlib_src and termlib_src ~= "" then
  package.path = termlib_src .. "/?.lua;" .. termlib_src .. "/?/init.lua;" .. package.path
end
-- Direct invocation from the repository checkout: examples/reference/tasks.
package.path = here .. "/../../../src/?.lua;" .. here .. "/../../../src/?/init.lua;"
  .. package.path

local store = require("tasks.store")
local format = require("tasks.format")

local path = os.getenv("TASKS_FILE") or ".tasks.txt"
local action, operand
local i = 1
local argv = arg or {}
while i <= #argv do
  local value = argv[i]
  if value == "--file" then
    i = i + 1; path = argv[i] or path
  elseif value == "--add" then
    i = i + 1; action, operand = "add", argv[i] or ""
  elseif value == "--done" then
    i = i + 1; action, operand = "done", tonumber(argv[i] or "")
  elseif value == "--remove" then
    i = i + 1; action, operand = "remove", tonumber(argv[i] or "")
  elseif value == "--list" then
    action = "list"
  elseif value == "--help" or value == "-h" then
    action = "help"
  elseif value == "--tui" then
    action = "tui"
  else
    io.stderr:write("tasks: unknown argument " .. tostring(value) .. "\n")
    os.exit(2)
  end
  i = i + 1
end

local function print_usage()
  print("usage: tasks [--file PATH] [--list | --add TEXT | --done N | --remove N]")
  print("       tasks [--file PATH] [--tui]  (interactive, needs TermLib)")
end

if action == "help" then
  print_usage()
  os.exit(0)
end

if action == "list" then
  local tasks = store.load(path)
  for index, task in ipairs(tasks) do print(format.line(task, index)) end
  print(format.summary(tasks))
  os.exit(0)
end

if action == "add" or action == "done" or action == "remove" then
  local tasks = store.load(path)
  if action == "add" then
    local task, err = store.add(tasks, operand)
    if not task then io.stderr:write("tasks: " .. tostring(err) .. "\n"); os.exit(1) end
  elseif action == "done" then
    if not store.toggle(tasks, operand) then
      io.stderr:write("tasks: no task " .. tostring(operand) .. "\n"); os.exit(1)
    end
  elseif action == "remove" then
    if not store.remove(tasks, operand) then
      io.stderr:write("tasks: no task " .. tostring(operand) .. "\n"); os.exit(1)
    end
  end
  local ok, err = store.save(path, tasks)
  if not ok then io.stderr:write("tasks: cannot save: " .. tostring(err) .. "\n"); os.exit(1) end
  print(format.summary(tasks))
  os.exit(0)
end

-- Interactive TUI (TermLib public API only).
local tui = require("termlib")
local app = tui.app{ mouse = true }
local tasks = store.load(path)
local query = ""

local summary = tui.label{ text = format.summary(tasks), style = "dim" }
local filter = tui.input{ placeholder = "filter (Ctrl-F)", height = 1 }
local list = tui.list{ items = {}, marker = "▸ ", flex = 1 }
local header = tui.box{ direction = "row", height = 1 }
header:add(tui.label{ text = " Tasks ", style = "bold cyan" })
header:add(summary)
local root = tui.box{ direction = "column" }
root:add(header)
root:add(filter)
root:add(tui.box{ border = "rounded", title = " Tasks ", flex = 1 }):add(list)
root:add(tui.label{ text = " a add  Enter toggle  d delete  Ctrl-F filter  Ctrl-Q quit ", style = "dim" })

local visible = {}

local function refresh(select_index)
  visible = store.visible(tasks, query)
  local labels = {}
  for j, index in ipairs(visible) do
    labels[j] = format.line(tasks[index], index)
  end
  list:set_items(labels)
  if select_index then
    for j, index in ipairs(visible) do
      if index == select_index then list:select(j, false); break end
    end
  end
  summary:set_text(format.summary(tasks))
end

local function save()
  local ok, err = store.save(path, tasks)
  if not ok then summary:set_text("save failed: " .. tostring(err)) end
end

local function selected_index()
  return visible[list.selected]
end

local function add_dialog()
  local input = tui.input{ placeholder = "new task..." }
  local dialog
  input.on_submit = function(value)
    local task = store.add(tasks, value)
    if task then
      save()
      refresh(#tasks)
      if dialog then dialog:close() end
      app:focus_widget(list)
    end
  end
  dialog = tui.dialog{
    title = "Add task", width = 56, height = 5, content = input,
    buttons = {
      { text = "Add", close = false, on_click = function() input.on_submit(input.value) end },
      { text = "Cancel" },
    },
    on_close = function() app:focus_widget(list) end,
  }
  dialog:open(app)
end

filter.on_change = function(value)
  query = value or ""
  refresh(selected_index())
end
list.on_select = function(_, row)
  local index = visible[row]
  if index and store.toggle(tasks, index) then
    save()
    refresh(index)
  end
end
list.on_key_cb = function(event)
  if event.key == "d" then
    local index = selected_index()
    if index then
      store.remove(tasks, index)
      save()
      refresh()
    end
    return true
  elseif event.key == "a" then
    add_dialog()
    return true
  elseif event.key == "f" and event.ctrl then
    app:focus_widget(filter)
    return true
  end
  return false
end
app.on_key = function(event)
  if event.ctrl and event.key == "f" then app:focus_widget(filter); return end
  if event.ctrl and event.key == "q" then app:quit(); return end
end

refresh()
app:set_root(root)
app:focus_widget(list)
app:run()
