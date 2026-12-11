-- Kitchen-sink demo: menu, input, checkbox, list, table, progress and spinner.

local here = (arg and arg[0]) or ""
local root = here:match("^(.*)[/\\]examples[/\\][^/\\]*$")
if root == nil or root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local tui = require("termlib")

local app = tui.app()

local root_box = tui.box{ direction = "row", gap = 1 }
local left = root_box:add(tui.box{
  border = "rounded", title = "Menu", padding = 1, gap = 1,
  flex = 1,
})
local right = root_box:add(tui.box{
  border = "rounded", title = "Playground", padding = 1, gap = 1,
  flex = 2,
})

local input, check, progress

left:add(tui.menu{ items = {
  { label = "Focus input", key = "i", action = function() app:focus_widget(input) end },
  { label = "Toggle check", key = "c", action = function() check:toggle() end },
  { label = "Half progress", key = "p", action = function() progress:set(0.5) end },
  { label = "Quit", key = "q", action = function() app:quit() end },
}, flex = 1 })
left:add(tui.spinner{})

input = right:add(tui.input{
  placeholder = "type to move the progress bar",
  on_change = function(value)
    progress:set(math.min(1, #value / 20))
  end,
})
check = right:add(tui.checkbox{ label = "Enabled" })
right:add(tui.list{
  items = { "alpha", "beta", "gamma", "delta", "epsilon" },
  flex = 1,
})
progress = right:add(tui.progress{ value = 0.4, label = "load" })
right:add(tui.table{
  columns = { { title = "Key", width = 8 }, { title = "Value", width = 10 } },
  rows = { { "a", "1" }, { "b", "2" }, { "c", "3" } },
  flex = 1,
})

app:set_root(root_box)
app:run()
