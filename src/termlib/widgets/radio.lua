-- TermLib: Radio group. Up/Down move, Space/Enter selects.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Radio = Widget.extend()
Radio.__name = "Radio"

function Radio:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.items = opts.items or {}
  self.selected = opts.selected or 1
  self.on_change = opts.on_change
  self.focusable = true
end

function Radio:value()
  local item = self.items[self.selected]
  if type(item) == "table" then return item.value ~= nil and item.value or item.text end
  return item
end

function Radio:label(item)
  if type(item) == "table" then return item.label or item.text or tostring(item) end
  return tostring(item)
end

function Radio:_select(index, notify)
  index = math.max(1, math.min(#self.items, index))
  local changed = index ~= self.selected
  self.selected = index
  if changed and notify and self.on_change then self.on_change(self:value(), index) end
  self:invalidate()
end

function Radio:preferred_size(max_w, max_h)
  local w = 0
  for _, item in ipairs(self.items) do
    w = math.max(w, unicode.strwidth(self:label(item)) + 6)
  end
  return math.min(w, max_w or math.huge), math.min(math.max(1, #self.items), max_h or math.huge)
end

function Radio:on_key(event)
  local n = #self.items
  if n == 0 then return false end
  if event.key == "up" then
    self:_select((self.selected - 2) % n + 1, true)
  elseif event.key == "down" then
    self:_select(self.selected % n + 1, true)
  elseif event.key == "home" then
    self:_select(1, true)
  elseif event.key == "end" then
    self:_select(n, true)
  elseif event.key == "space" or event.key == "enter" then
    self:_select(self.selected, true)
  else
    return false
  end
  return true
end

function Radio:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    local index = event.y - self.y + 1
    if self.items[index] then self:_select(index, true) end
    return true
  end
  return false
end

function Radio:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  for i = 1, math.min(#self.items, self.h) do
    local mark = i == self.selected and "(•)" or "( )"
    local line = mark .. " " .. self:label(self.items[i])
    local role = i == self.selected and "radio_selected" or "radio"
    screen:print(self.x, self.y + i - 1, unicode.fit(line, self.w), self:style_of(role))
  end
end

return Radio
