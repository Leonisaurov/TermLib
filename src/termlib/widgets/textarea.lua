-- TermLib: multi-line text editor widget.
-- Enter splits lines, Backspace merges, arrows/Home/End/PageUp/PageDown move.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Textarea = Widget.extend()
Textarea.__name = "Textarea"

function Textarea:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.readonly = opts.readonly or false
  self.lines = {}
  local text = opts.value or ""
  for line in (text .. "\n"):gmatch("(.-)\n") do self.lines[#self.lines + 1] = line end
  if #self.lines == 0 then self.lines = { "" } end
  self.cursor_line = 1
  self.cursor_col = 1
  self.scroll = 1
  self.on_change = opts.on_change
  self.focusable = true
end

function Textarea:text()
  return table.concat(self.lines, "\n")
end

function Textarea:set_value(v)
  self.lines = {}
  for line in ((v or "") .. "\n"):gmatch("(.-)\n") do self.lines[#self.lines + 1] = line end
  if #self.lines == 0 then self.lines = { "" } end
  self.cursor_line = 1
  self.cursor_col = 1
  self.scroll = 1
  self:invalidate()
end

function Textarea:_changed()
  if self.on_change then self.on_change(self:text()) end
  self:invalidate()
end

function Textarea:_line_chars(i)
  return unicode.split(self.lines[i])
end

function Textarea:_clamp()
  self.cursor_line = math.max(1, math.min(#self.lines, self.cursor_line))
  local n = #self:_line_chars(self.cursor_line)
  self.cursor_col = math.max(1, math.min(n + 1, self.cursor_col))
end

function Textarea:preferred_size(max_w, max_h)
  local longest = 0
  for _, line in ipairs(self.lines) do
    longest = math.max(longest, unicode.strwidth(line))
  end
  return math.min(math.max(10, longest), max_w or math.huge),
         math.min(math.max(3, #self.lines), max_h or math.huge)
end

function Textarea:on_key(event)
  local line = self.lines[self.cursor_line]
  local chars = self:_line_chars(self.cursor_line)
  local editable = not self.readonly

  if event.key == "enter" then
    if not editable then return false end
    local left = table.concat(chars, "", 1, self.cursor_col - 1)
    local right = table.concat(chars, "", self.cursor_col)
    self.lines[self.cursor_line] = left
    table.insert(self.lines, self.cursor_line + 1, right)
    self.cursor_line = self.cursor_line + 1
    self.cursor_col = 1
    self:_changed()
    return true
  elseif event.key == "backspace" then
    if not editable then return false end
    if self.cursor_col > 1 then
      table.remove(chars, self.cursor_col - 1)
      self.lines[self.cursor_line] = table.concat(chars)
      self.cursor_col = self.cursor_col - 1
    elseif self.cursor_line > 1 then
      local prev = self.lines[self.cursor_line - 1]
      local prev_len = #self:_line_chars(self.cursor_line - 1)
      self.lines[self.cursor_line - 1] = prev .. line
      table.remove(self.lines, self.cursor_line)
      self.cursor_line = self.cursor_line - 1
      self.cursor_col = prev_len + 1
    end
    self:_changed()
    return true
  elseif event.key == "delete" then
    if not editable then return false end
    if self.cursor_col <= #chars then
      table.remove(chars, self.cursor_col)
      self.lines[self.cursor_line] = table.concat(chars)
    elseif self.cursor_line < #self.lines then
      self.lines[self.cursor_line] = line .. self.lines[self.cursor_line + 1]
      table.remove(self.lines, self.cursor_line + 1)
    end
    self:_changed()
    return true
  elseif event.key == "left" then
    if self.cursor_col > 1 then
      self.cursor_col = self.cursor_col - 1
    elseif self.cursor_line > 1 then
      self.cursor_line = self.cursor_line - 1
      self.cursor_col = #self:_line_chars(self.cursor_line) + 1
    end
    self:invalidate()
    return true
  elseif event.key == "right" then
    if self.cursor_col <= #chars then
      self.cursor_col = self.cursor_col + 1
    elseif self.cursor_line < #self.lines then
      self.cursor_line = self.cursor_line + 1
      self.cursor_col = 1
    end
    self:invalidate()
    return true
  elseif event.key == "up" then
    self.cursor_line = self.cursor_line - 1
    self:_clamp()
    self:invalidate()
    return true
  elseif event.key == "down" then
    self.cursor_line = self.cursor_line + 1
    self:_clamp()
    self:invalidate()
    return true
  elseif event.key == "home" then
    self.cursor_col = 1
    self:invalidate()
    return true
  elseif event.key == "end" then
    self.cursor_col = #chars + 1
    self:invalidate()
    return true
  elseif event.key == "pageup" then
    self.cursor_line = self.cursor_line - math.max(1, self.h - 1)
    self:_clamp()
    self:invalidate()
    return true
  elseif event.key == "pagedown" then
    self.cursor_line = self.cursor_line + math.max(1, self.h - 1)
    self:_clamp()
    self:invalidate()
    return true
  elseif event.text and event.text ~= "" and not event.ctrl and not event.alt
         and editable and unicode.strwidth(event.text) > 0 then
    table.insert(chars, self.cursor_col, event.text)
    self.lines[self.cursor_line] = table.concat(chars)
    self.cursor_col = self.cursor_col + 1
    self:_changed()
    return true
  end
  return false
end

function Textarea:on_paste(event)
  if self.readonly then return false end
  local text = (event.text or ""):gsub("\r\n", "\n")
  local parts = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do parts[#parts + 1] = line end
  if #parts == 0 then return true end
  local line = self.lines[self.cursor_line]
  local chars = self:_line_chars(self.cursor_line)
  local left = table.concat(chars, "", 1, self.cursor_col - 1)
  local right = table.concat(chars, "", self.cursor_col)
  self.lines[self.cursor_line] = left .. parts[1]
  for i = 2, #parts do
    table.insert(self.lines, self.cursor_line + i - 1, parts[i])
  end
  self.lines[self.cursor_line + #parts - 1] = self.lines[self.cursor_line + #parts - 1] .. right
  self.cursor_line = self.cursor_line + #parts - 1
  self.cursor_col = #self:_line_chars(self.cursor_line) + 1
  self:_changed()
  return true
end

function Textarea:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local st = self:style_of(self.focused and "textarea_focused" or "textarea", self.style)

  -- keep the cursor visible
  if self.cursor_line < self.scroll then self.scroll = self.cursor_line end
  if self.cursor_line >= self.scroll + self.h then self.scroll = self.cursor_line - self.h + 1 end
  self.scroll = math.max(1, math.min(self.scroll, math.max(1, #self.lines)))

  local cursor_x, cursor_y
  for i = 0, self.h - 1 do
    local idx = self.scroll + i
    local line = self.lines[idx]
    if not line then break end
    screen:print(self.x, self.y + i, unicode.fit(line, self.w), st)
    if idx == self.cursor_line then
      local prefix = table.concat(self:_line_chars(idx), "", 1, self.cursor_col - 1)
      cursor_x = self.x + math.min(self.w - 1, unicode.strwidth(prefix))
      cursor_y = self.y + i
    end
  end

  -- scrollbar on the right edge when the content overflows
  if #self.lines > self.h and self.w > 2 then
    local track = self.h
    local size = math.max(1, math.floor(track * track / #self.lines))
    local pos = math.floor((track - size) * (self.scroll - 1) / math.max(1, #self.lines - track))
    local sst = self:style_of("scrollbar")
    for i = 0, track - 1 do
      local ch = (i >= pos and i < pos + size) and "█" or "│"
      screen:set(self.x + self.w - 1, self.y + i, ch, sst)
    end
  end

  if self.focused and cursor_x then
    screen:set_cursor(cursor_x, cursor_y, true)
  end
end

return Textarea
