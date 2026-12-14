-- TermLib: FilePicker - a modal file/directory chooser.
--
--   local picker = tui.filepicker{
--     start = ".",
--     mode = "file",                 -- or "dir"
--     extensions = { "sqlite", "db" },-- optional: only list/accept these
--     on_select = function(path) ... end,
--   }
--   picker:open(app)
--
-- The explorer lists the directory, the filter input narrows it, Enter opens a
-- directory (or chooses a file) and the buttons confirm. Escape cancels.

local Box = require("termlib.widgets.box")
local Label = require("termlib.widgets.label")
local Input = require("termlib.widgets.input")
local FileExplorer = require("termlib.widgets.fileexplorer")
local Dialog = require("termlib.widgets.dialog")
local util = require("termlib.util")

local FilePicker = Dialog.extend(Dialog)
FilePicker.__name = "FilePicker"

local function has_extension(path, extensions)
  if not extensions or #extensions == 0 then return true end
  local lower = path:lower()
  for _, ext in ipairs(extensions) do
    local suffix = "." .. ext:lower()
    if #lower >= #suffix and lower:sub(-#suffix) == suffix then return true end
  end
  return false
end

function FilePicker:init(opts)
  opts = opts or {}
  self.mode = opts.mode or "file"
  self.extensions = opts.extensions
  self.on_select = opts.on_select
  self.on_cancel = opts.on_cancel
  self.path_label = Label.new{ text = opts.start or "." }
  self.filter_input = Input.new{ placeholder = "filter…", height = 1 }
  self.explorer = FileExplorer.new{ path = opts.start or ".", flex = 1 }
  self.explorer.on_change_dir = function(path) self.path_label:set_text(path) end
  self.explorer.on_open = function(path, entry)
    if entry and not entry.is_dir and has_extension(path, self.extensions) then
      self:choose(path)
    else
      self.explorer:set_path(path)
      self.path_label:set_text(path)
    end
  end
  self.filter_input.on_change = function(value) self.explorer:set_filter(value) end

  local content = Box.new{ direction = "column", flex = 1, gap = 1 }
  content:add(self.path_label)
  content:add(self.filter_input)
  content:add(self.explorer)

  Dialog.init(self, {
    title = opts.title or (self.mode == "dir" and "Choose directory" or "Open file"),
    width = opts.width or 64,
    height = opts.height or 20,
    padding = 1,
    content = content,
    buttons = {
      { text = self.mode == "dir" and "Choose" or "Open", on_click = function()
          local entry = self.explorer:current()
          if self.mode == "dir" then
            self:choose(entry and entry.is_dir and entry.path or self.explorer.path)
          elseif entry and not entry.is_dir then
            if has_extension(entry.path, self.extensions) then self:choose(entry.path) end
          end
        end },
      { text = "Cancel", on_click = function() self:_cancel() end },
    },
  })
end

--- Called with the chosen path; closes the dialog.
function FilePicker:choose(path)
  if self.on_select then self.on_select(path, self) end
  self:close()
end

function FilePicker:_cancel()
  if self.on_cancel then self.on_cancel(self) end
end

function FilePicker:open(app)
  Dialog.open(self, app)
  if self.app then self.app:focus_widget(self.explorer) end
  return self
end

return FilePicker
