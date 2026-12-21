-- Dual-pane file manager: copy (F5), move (F6), delete (F8), refresh (F9).
-- Tab switches the active pane (each explorer is focusable).

local here = (arg and arg[0]) or ""
local root_dir = here:match("^(.*)[/\\]examples[/\\][^/\\]*$")
if root_dir == nil or root_dir == "" then root_dir = "." end
package.path = root_dir .. "/src/?.lua;" .. root_dir .. "/src/?/init.lua;" .. (package.path or "")

local tui = require("termlib")

local function quote(s) return tui.util.shell_quote(s) end

local app = tui.app({ mouse = true })

local root = tui.box{ direction = "column" }
local panes = root:add(tui.splitpane{ direction = "row", ratio = 0.5, flex = 1 })

local left_box = panes:add(tui.box{ border = "rounded", title = " Left " })
local left = left_box:add(tui.fileexplorer{ path = ".", flex = 1 })
local right_box = panes:add(tui.box{ border = "rounded", title = " Right " })
local right = right_box:add(tui.fileexplorer{ path = ".", flex = 1 })

local status = root:add(tui.label(""))

local function active()
  if left.focused then return left end
  if right.focused then return right end
  return left
end

local function other(explorer)
  return explorer == left and right or left
end

local function refresh_all()
  left:refresh()
  right:refresh()
end

local function transfer(move)
  local source = active()
  local entry = source:current()
  if not entry then return end
  local destination = other(source).path
  local cmd = (move and "mv" or "cp -r") .. " " .. quote(entry.path) .. " " .. quote(destination) .. " 2>&1"
  local ok = os.execute(cmd)
  status.text = string.format(" %s %s -> %s (%s)",
    move and "moved" or "copied", entry.name, destination,
    (ok == true or ok == 0) and "ok" or "failed")
  refresh_all()
end

local function delete()
  local entry = active():current()
  if not entry then return end
  local dialog
  dialog = tui.dialog{
    title = "Delete",
    message = "Delete " .. entry.path .. " ?",
    buttons = {
      { text = "Delete", on_click = function()
        os.execute("rm -rf " .. quote(entry.path))
        status.text = " deleted " .. entry.path
        refresh_all()
      end },
      { text = "Cancel" },
    },
  }
  dialog:open(app)
end

app.on_key = function(event)
  if event.key == "f5" then
    transfer(false)
  elseif event.key == "f6" then
    transfer(true)
  elseif event.key == "f8" then
    delete()
  elseif event.key == "f9" then
    refresh_all()
  elseif event.ctrl and event.key == "q" then
    app:quit()
  end
end

app:every(200, function()
  local explorer = active()
  local entry = explorer:current()
  status.text = string.format(
    " %s  ·  %s  ·  F5 copy  F6 move  F8 delete  F9 refresh  Tab switch  Ctrl-Q quit",
    explorer.path, entry and entry.name or "-")
  status:invalidate()
end)

app:set_root(root)
app:run()
