-- Capture scenario: editing a large document (10 000 lines) with the Editor.
local tui = require("termlib")
local highlighter = require("studio.highlighter")

local lines = {}
for i = 1, 10000 do
  lines[i] = string.format("local value_%d = %d -- generated line %d", i, i * 7, i)
end

local app = tui.app()
local root = tui.box{ direction = "column", gap = 0 }
root:add(tui.label{
  text = " 10 000-line document · PgDn/PgDn/Down · Ctrl-C quits ",
  style = "bold cyan",
})
local editor = root:add(tui.editor{
  text = table.concat(lines, "\n"),
  show_numbers = true,
  highlight = highlighter.lua,
  flex = 1,
})
editor:goto_line(9000, 1)
app:set_root(root)
app:run()
