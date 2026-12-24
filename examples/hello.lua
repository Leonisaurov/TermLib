-- Hello world TermLib app: a box, two labels and two buttons.

-- Allow running directly from the repository root (the luamake launcher
-- already sets package.path correctly).
local here = (arg and arg[0]) or ""
local root = here:match("^(.*)[/\\]examples[/\\][^/\\]*$")
if root == nil or root == "" then root = "." end
package.path = root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. (package.path or "")

local tui = require("termlib")

local app = tui.app({ mouse = true })

local box = tui.box{
  border = "rounded",
  title = "TermLib",
  padding = 1,
  gap = 1,
}
box:add(tui.label("A tiny terminal UI in pure Lua."))
box:add(tui.label{ text = "Tab moves focus, Enter activates, Ctrl-C quits.", style = "bright_black" })

local greet = tui.button{ text = "Say hello" }
greet.on_click = function(self)
  self.text = "Hello, Lua!"
end
box:add(greet)
box:add(tui.button{ text = "Quit", on_click = function() app:quit() end })

app:set_root(box)
app:run()
