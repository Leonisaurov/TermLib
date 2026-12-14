-- TermLib: CommandPalette - a filterable command list over a commands
-- registry (termlib.commands). Typing filters, arrows move, Enter runs the
-- selected command and Escape closes; the widget owns no global state.
--
--   local palette = tui.widgets.CommandPalette.new{
--     commands = app.commands,
--     on_run = function (command) ... end,
--     on_close = function () app:pop_layer() end,
--   }
--   app:push_layer(palette)

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local CommandPalette = Widget.extend()
CommandPalette.__name = "CommandPalette"

function CommandPalette:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.commands = opts.commands
  self.query = opts.query or ""
  self.placeholder = opts.placeholder or "Type a command..."
  self.selected = 1
  self.on_run = opts.on_run
  self.on_close = opts.on_close
  self.focusable = true
  self:_refresh()
end

--- Recompute the matches for the current query.
function CommandPalette:_refresh()
  local matches = {}
  if self.commands then
    matches = self.commands:palette(self.query)
  end
  self.matches = matches
  if self.selected > #matches then self.selected = math.max(1, #matches) end
  return matches
end

function CommandPalette:set_commands(commands)
  self.commands = commands
  self.selected = 1
  self:_refresh()
  self:invalidate()
end

function CommandPalette:set_query(query)
  self.query = query or ""
  self.selected = 1
  self:_refresh()
  self:invalidate()
end

--- Run the selected command (its `run` plus the on_run callback).
function CommandPalette:run_selected()
  local command = self.matches[self.selected]
  if not command then return false end
  if self.on_run then self.on_run(command) end
  if command.run then command.run(command) end
  if self.on_close then self.on_close() end
  return true
end

-- Length in bytes of the last UTF-8 sequence (so backspace removes one
-- codepoint, not one byte).
local function utf8_char_length(text)
  local last = text:sub(-1):byte() or 0
  if last < 0x80 then return 1 end
  if last < 0xE0 then return 2 end
  if last < 0xF0 then return 3 end
  return 4
end

function CommandPalette:on_key(event)
  if event.key == "up" then
    if #self.matches > 0 then
      self.selected = (self.selected - 2) % #self.matches + 1
      self:invalidate()
    end
    return true
  elseif event.key == "down" then
    if #self.matches > 0 then
      self.selected = self.selected % #self.matches + 1
      self:invalidate()
    end
    return true
  elseif event.key == "enter" then
    self:run_selected()
    return true
  elseif event.key == "escape" then
    if self.on_close then self.on_close() end
    return true
  elseif event.key == "backspace" then
    if #self.query > 0 then
      self:set_query(self.query:sub(1, #self.query - utf8_char_length(self.query)))
    end
    return true
  elseif event.type == "key" and event.text and event.text ~= ""
    and not event.ctrl and not event.alt and event.key ~= "space" then
    self:set_query(self.query .. event.text)
    return true
  elseif event.key == "space" then
    self:set_query(self.query .. " ")
    return true
  end
  return false
end

function CommandPalette:preferred_size(max_w, max_h)
  local width = unicode.strwidth(self.placeholder) + 4
  for _, match in ipairs(self.matches or {}) do
    width = math.max(width, unicode.strwidth(match.description ~= "" and match.description or match.name) + 6)
  end
  width = math.max(width, 30)
  local height = math.min(#(self.matches or {}) + 2, 12)
  return math.min(width, max_w or math.huge), math.min(height, max_h or math.huge)
end

function CommandPalette:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local input_style = self:style_of(self.focused and "input_focused" or "input")
  local cursor = self.focused and "▏" or ""
  local line = "> " .. self.query .. cursor
  if self.query == "" then
    line = "> " .. self.placeholder .. cursor
  end
  screen:print(self.x, self.y, unicode.fit(line, self.w), input_style)
  local rows = math.max(0, self.h - 1)
  for index = 1, math.min(rows, #(self.matches or {})) do
    local match = self.matches[index]
    local text = match.description ~= "" and match.description or match.name
    local prefix = match.group and match.group ~= "general" and (match.group .. ": ") or ""
    local row = (index == self.selected and "▶ " or "  ") .. prefix .. text
    local role = index == self.selected and "list_selected" or "list"
    screen:print(self.x, self.y + index, unicode.fit(row, self.w), self:style_of(role))
  end
end

return CommandPalette
