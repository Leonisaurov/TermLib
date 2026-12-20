-- TermLib: pure-Lua terminal UI toolkit.
--
--   local tui = require("termlib")
--   local app = tui.app()
--   local box = tui.box{ border = "rounded", title = "Hello", padding = 1 }
--   box:add(tui.label("Press the button or Ctrl-C to quit"))
--   box:add(tui.button{ text = "Quit", on_click = function() app:quit() end })
--   app:set_root(box)
--   app:run()
--
-- Add src/?.lua and src/?/init.lua to package.path (or use the bundled build).

local M = { version = "0.5.0-dev" }

M.ansi = require("termlib.ansi")
M.caps = require("termlib.caps")
M.utf8 = require("termlib.utf8")
M.unicode = require("termlib.unicode")
M.wcwidth = require("termlib.wcwidth")
M.style = require("termlib.style")
M.screen = require("termlib.screen")
M.keys = require("termlib.input") -- parser/encoder; the Input widget is tui.input
M.terminal = require("termlib.terminal")
M.event = require("termlib.event")
M.async = require("termlib.async")
M.reactive = require("termlib.reactive")
M.size = require("termlib.size")
M.util = require("termlib.util")
M.document = require("termlib.document")
M.widget = require("termlib.widget")
M.theme = require("termlib.theme")
M.commands = require("termlib.commands")
M.inspect = require("termlib.inspect")
M.json = require("termlib.json")
M.lsp = require("termlib.lsp")
M.plugin = require("termlib.plugin")

local App = require("termlib.app")
M.App = App
M.app = App.new

local widget_modules = {
  { class = "Box", module = "box", ctor = "box" },
  { class = "Label", module = "label", ctor = "label" },
  { class = "Button", module = "button", ctor = "button" },
  { class = "Input", module = "input", ctor = "input" },
  { class = "Textarea", module = "textarea", ctor = "textarea" },
  { class = "List", module = "list", ctor = "list" },
  { class = "Menu", module = "menu", ctor = "menu" },
  { class = "Table", module = "table", ctor = "table" },
  { class = "DataGrid", module = "datagrid", ctor = "datagrid" },
  { class = "VirtualList", module = "virtuallist", ctor = "virtuallist" },
  { class = "Progress", module = "progress", ctor = "progress" },
  { class = "Checkbox", module = "checkbox", ctor = "checkbox" },
  { class = "Spinner", module = "spinner", ctor = "spinner" },
  { class = "Grid", module = "grid", ctor = "grid" },
  { class = "ScrollView", module = "scrollview", ctor = "scrollview" },
  { class = "SplitPane", module = "splitpane", ctor = "splitpane" },
  { class = "Popup", module = "popup", ctor = "popup" },
  { class = "Tabs", module = "tabs", ctor = "tabs" },
  { class = "TreeView", module = "treeview", ctor = "treeview" },
  { class = "Radio", module = "radio", ctor = "radio" },
  { class = "Slider", module = "slider", ctor = "slider" },
  { class = "Sparkline", module = "sparkline", ctor = "sparkline" },
  { class = "Select", module = "select", ctor = "select" },
  { class = "Dialog", module = "dialog", ctor = "dialog" },
  { class = "Markdown", module = "markdown", ctor = "markdown" },
  { class = "Editor", module = "editor", ctor = "editor" },
  { class = "FileExplorer", module = "fileexplorer", ctor = "fileexplorer" },
  { class = "FilePicker", module = "filepicker", ctor = "filepicker" },
  { class = "Form", module = "form", ctor = "form" },
  { class = "Dock", module = "dock", ctor = "dock" },
  { class = "ContextMenu", module = "contextmenu", ctor = "contextmenu" },
  { class = "Notifications", module = "notifications", ctor = "notifications" },
  { class = "DiffView", module = "diffview", ctor = "diffview" },
  { class = "CommandPalette", module = "commandpalette", ctor = "commandpalette" },
}

M.tooltip = require("termlib.widgets.tooltip")

M.widgets = {}
for _, entry in ipairs(widget_modules) do
  local cls = require("termlib.widgets." .. entry.module)
  M.widgets[entry.class] = cls
  M[entry.ctor] = cls.new
end

return M
