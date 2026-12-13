-- TermLib: single-line text input.
-- Editing keys: arrows, Home/End, Backspace/Delete, Ctrl+A/E/U/K/W.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Input = Widget.extend()
Input.__name = "Input"

function Input:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.value = opts.value or ""
  self.placeholder = opts.placeholder or ""
  self.mask = opts.mask
  self.max_length = opts.max_length
  self.on_change = opts.on_change
  self.on_submit = opts.on_submit
  self.min_width = opts.min_width or 16
  self.focusable = true
  self.scroll = 1
  self.cursor = #self:_chars() + 1
end

function Input:_chars()
  return unicode.split(self.value)
end

function Input:_set(chars, cursor)
  self.value = table.concat(chars)
  self.cursor = math.max(1, math.min(#chars + 1, cursor))
  if self.on_change then self.on_change(self.value) end
  self:invalidate()
end

--- Current value (the `value` field is public too; this avoids shadowing).
function Input:get_value()
  return self.value
end

--- Set the value programmatically (cursor moves to the end).
function Input:set_value(v)
  self.value = v or ""
  self.cursor = #self:_chars() + 1
  self.scroll = 1
  self:invalidate()
end

function Input:preferred_size(max_w, max_h)
  local w = math.max(self.min_width, unicode.strwidth(self.placeholder) + 2)
  return math.min(w, max_w or math.huge), 1
end

function Input:on_key(event)
  local chars = self:_chars()
  if event.ctrl then
    if event.key == "a" then
      self.cursor = 1
    elseif event.key == "e" then
      self.cursor = #chars + 1
    elseif event.key == "u" then
      for i = self.cursor - 1, 1, -1 do table.remove(chars, i) end
      self:_set(chars, 1)
    elseif event.key == "k" then
      for i = #chars, self.cursor, -1 do table.remove(chars, i) end
      self:_set(chars, self.cursor)
    elseif event.key == "w" then
      local i = self.cursor - 1
      while i >= 1 and chars[i]:match("%s") do i = i - 1 end
      while i >= 1 and not chars[i]:match("%s") do i = i - 1 end
      for j = self.cursor - 1, i + 1, -1 do table.remove(chars, j) end
      self:_set(chars, i + 1)
    else
      return false
    end
    self:invalidate()
    return true
  end

  if event.key == "left" then
    self.cursor = math.max(1, self.cursor - 1)
  elseif event.key == "right" then
    self.cursor = math.min(#chars + 1, self.cursor + 1)
  elseif event.key == "home" then
    self.cursor = 1
  elseif event.key == "end" then
    self.cursor = #chars + 1
  elseif event.key == "backspace" then
    if self.cursor > 1 then
      table.remove(chars, self.cursor - 1)
      self:_set(chars, self.cursor - 1)
    end
  elseif event.key == "delete" then
    if self.cursor <= #chars then
      table.remove(chars, self.cursor)
      self:_set(chars, self.cursor)
    end
  elseif event.key == "enter" then
    if self.on_submit then self.on_submit(self.value) end
  elseif event.text and event.text ~= "" and not event.ctrl and not event.alt then
    if unicode.strwidth(event.text) <= 0 then return true end
    if self.max_length and #chars >= self.max_length then return true end
    table.insert(chars, self.cursor, event.text)
    self:_set(chars, self.cursor + 1)
  else
    return false
  end
  self:invalidate()
  return true
end

function Input:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    -- approximate: put the cursor at the clicked column
    local col = math.max(1, event.x - self.x + self.scroll)
    local chars = self:_chars()
    local acc, idx = 0, #chars + 1
    for i, ch in ipairs(chars) do
      local w = math.max(0, unicode.strwidth(ch))
      if acc + w >= col then idx = i; break end
      acc = acc + w
    end
    self.cursor = idx
    self:invalidate()
    return true
  end
  return false
end

function Input:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local st = self:style_of(self.focused and "input_focused" or "input", self.style)
  local chars = self:_chars()
  local shown = {}
  for i, ch in ipairs(chars) do
    if self.mask then
      shown[i] = type(self.mask) == "string" and self.mask or "*"
    else
      shown[i] = ch
    end
  end
  local text = table.concat(shown)

  if #chars == 0 and self.placeholder ~= "" then
    screen:print(self.x, self.y, unicode.fit(self.placeholder, self.w), self:style_of("input_placeholder"))
  else
    local before = table.concat(shown, "", 1, self.cursor - 1)
    local col = unicode.strwidth(before) + 1
    if col < self.scroll then self.scroll = col end
    if col > self.scroll + self.w - 1 then self.scroll = col - self.w + 1 end
    self.scroll = math.max(1, self.scroll)
    screen:print(self.x, self.y, unicode.slice(text, self.scroll - 1, self.w), st)
  end

  if self.focused then
    local before = table.concat(shown, "", 1, self.cursor - 1)
    local col = unicode.strwidth(before) + 1
    local cx = self.x + math.max(0, math.min(self.w - 1, col - self.scroll))
    screen:set_cursor(cx, self.y, true)
  end
end

return Input
