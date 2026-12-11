-- Todo app: add with Enter, toggle with Enter on the list, delete with Delete,
-- Ctrl-S saves to todo.txt and Ctrl-Q quits.

local here = (arg and arg[0]) or ""
local root = here:match("^(.*)[/\\]examples[/\\][^/\\]*$")
if root == nil or root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

local file = "todo.txt"
local todos = {}

local function load()
  local f = io.open(file, "r")
  if not f then return end
  for line in f:lines() do
    local done, text = line:match("^%[([ x])%] (.*)$")
    if text then todos[#todos + 1] = { text = text, done = done == "x" } end
  end
  f:close()
end

local function save()
  local f = io.open(file, "w")
  if not f then return end
  for _, item in ipairs(todos) do
    f:write(item.done and "[x] " or "[ ] ", item.text, "\n")
  end
  f:close()
end

local function items()
  local out = {}
  for i, item in ipairs(todos) do
    out[i] = {
      text = (item.done and "✓ " or "○ ") .. item.text,
      style = item.done and "bright_black" or nil,
    }
  end
  return out
end

local app = tui.app()

local box = tui.box{
  border = "rounded",
  title = "Todo",
  padding = 1,
  gap = 1,
}
box:add(tui.label{
  text = "Enter adds / toggles · Delete removes · Ctrl-S saves · Ctrl-Q quits",
  style = "bright_black",
})
local input = box:add(tui.input{ placeholder = "What needs doing?" })
local list = box:add(tui.list{ items = {}, flex = 1, marker = " " })

local function refresh()
  list:set_items(items())
end

input.on_submit = function(value)
  if value == "" then return end
  todos[#todos + 1] = { text = value, done = false }
  input:set_value("")
  refresh()
  save()
end

list.on_select = function(_, index)
  if todos[index] then
    todos[index].done = not todos[index].done
    refresh()
    save()
  end
end

list.on_key = function(event, self)
  if event.key == "delete" or event.key == "backspace" then
    if todos[self.selected] then
      table.remove(todos, self.selected)
      refresh()
      save()
    end
    return true
  end
  return false
end

app.on_key = function(event)
  if event.ctrl and event.key == "s" then
    save()
  elseif event.ctrl and event.key == "q" then
    app:quit()
  end
end

load()
refresh()
app:set_root(box)
app:run()
