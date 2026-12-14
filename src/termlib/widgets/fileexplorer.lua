-- TermLib: FileExplorer - browse a directory tree.
-- Up/Down move, Enter opens (on_open callback for files, enter for dirs),
-- Backspace goes to the parent directory, "." toggles hidden files.
-- Uses the system `find` utility to list directories (documented dependency:
-- pure Lua cannot read directory entries without a C module).

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")
local util = require("termlib.util")

local FileExplorer = Widget.extend()
FileExplorer.__name = "FileExplorer"

function FileExplorer:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.path = opts.path or "."
  self.on_open = opts.on_open
  self.on_change_dir = opts.on_change_dir
  self.show_hidden = opts.show_hidden or false
  self.selected = 1
  self.offset = 1
  self.entries = {}
  self.focusable = true
  self:refresh()
end

function FileExplorer:set_path(path)
  self.path = path or "."
  self.selected = 1
  self.offset = 1
  self:refresh()
end

--- Filter the listing by a case-insensitive substring (nil shows all).
function FileExplorer:set_filter(pattern)
  self.filter = pattern
  self.selected = 1
  self:refresh()
end

local function matches(name, filter)
  if not filter or filter == "" then return true end
  return name:lower():find(filter:lower(), 1, true) ~= nil
end

--- Reload the directory listing.
function FileExplorer:refresh()
  local entries = {}
  local quoted = util.shell_quote(self.path)
  local out = util.exec_capture(
    "find " .. quoted .. " -mindepth 1 -maxdepth 1 -printf '%f\\t%y\\n' 2>/dev/null")
  for line in (out or ""):gmatch("[^\n]+") do
    local name, kind = line:match("^(.-)\t(.+)$")
    if name and name ~= "" and (self.show_hidden or name:sub(1, 1) ~= ".")
       and matches(name, self.filter) then
      entries[#entries + 1] = {
        name = name,
        is_dir = kind == "d",
        kind = kind,
        path = util.join(self.path, name),
      }
    end
  end
  table.sort(entries, function(a, b)
    if a.is_dir ~= b.is_dir then return a.is_dir end
    return a.name < b.name
  end)
  self.entries = entries
  self.selected = math.max(1, math.min(self.selected, math.max(1, #entries)))
  self:invalidate()
end

function FileExplorer:current()
  return self.entries[self.selected]
end

function FileExplorer:preferred_size(max_w, max_h)
  local w = unicode.strwidth(self.path)
  for _, entry in ipairs(self.entries) do
    w = math.max(w, unicode.strwidth(entry.name) + 4)
  end
  return math.min(w, max_w or math.huge),
         math.min(math.max(3, #self.entries + 1), max_h or math.huge)
end

function FileExplorer:on_key(event)
  local n = #self.entries
  if event.key == "up" then
    self.selected = math.max(1, self.selected - 1)
  elseif event.key == "down" then
    self.selected = math.min(math.max(1, n), self.selected + 1)
  elseif event.key == "home" then
    self.selected = 1
  elseif event.key == "end" then
    self.selected = math.max(1, n)
  elseif event.key == "enter" then
    local entry = self:current()
    if not entry then return true end
    if entry.is_dir then
      self:set_path(entry.path)
      if self.on_change_dir then self.on_change_dir(self.path) end
    elseif self.on_open then
      self.on_open(entry.path, entry)
    end
  elseif event.key == "backspace" then
    local parent = util.dirname(self.path)
    self:set_path(parent)
    if self.on_change_dir then self.on_change_dir(self.path) end
  elseif event.text == "." then
    self.show_hidden = not self.show_hidden
    self:refresh()
  else
    return false
  end
  self:invalidate()
  return true
end

function FileExplorer:on_mouse(event)
  if event.button == "wheel_up" then
    self.selected = math.max(1, self.selected - 1)
    self:invalidate()
    return true
  elseif event.button == "wheel_down" then
    self.selected = math.min(math.max(1, #self.entries), self.selected + 1)
    self:invalidate()
    return true
  elseif event.button == "left" and event.action == "press" then
    local index = self.offset + (event.y - self.y - 1)
    if self.entries[index] then
      self.selected = index
      local entry = self.entries[index]
      if entry.is_dir then
        self:set_path(entry.path)
        if self.on_change_dir then self.on_change_dir(self.path) end
      elseif self.on_open then
        self.on_open(entry.path, entry)
      end
      self:invalidate()
    end
    return true
  end
  return false
end

function FileExplorer:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local header = self:style_of("explorer_path")
  local normal = self:style_of("explorer")
  local selected_style = self:style_of(self.focused and "explorer_selected_focused" or "explorer_selected")
  local dir_style = self:style_of("explorer_dir")

  screen:print(self.x, self.y, unicode.fit(self.path, self.w), header)

  local rows = math.max(0, self.h - 1)
  if rows == 0 then return end
  if self.selected < self.offset then self.offset = self.selected end
  if self.selected >= self.offset + rows then self.offset = self.selected - rows + 1 end

  for i = 0, rows - 1 do
    local index = self.offset + i
    local entry = self.entries[index]
    if not entry then break end
    local icon = entry.is_dir and "▸ " or "  "
    local line = icon .. entry.name .. (entry.is_dir and "/" or "")
    local st = index == self.selected and selected_style or (entry.is_dir and dir_style or normal)
    screen:print(self.x, self.y + 1 + i, unicode.fit(line, self.w), st)
  end
end

return FileExplorer
