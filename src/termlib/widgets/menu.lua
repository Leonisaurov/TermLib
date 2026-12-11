-- TermLib: vertical menu with hotkeys.
-- Items: { label = "Open", key = "o", action = function() ... end }
-- or plain strings. Enter activates the selected item; pressing a hotkey
-- activates its item directly.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Menu = Widget.extend()
Menu.__name = "Menu"

function Menu:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.items = opts.items or {}
  self.selected = opts.selected or 1
  self.on_select = opts.on_select
  self.focusable = true
  self.marker = opts.marker or "> "
end

function Menu:label(item)
  if type(item) == "table" then return item.label or item.text or tostring(item) end
  return tostring(item)
end

function Menu:key_of(item)
  return type(item) == "table" and item.key or nil
end

function Menu:action_of(item)
  return type(item) == "table" and item.action or nil
end

function Menu:preferred_size(max_w, max_h)
  local w = 0
  for _, item in ipairs(self.items) do
    local k = self:key_of(item)
    w = math.max(w, unicode.strwidth(self:label(item)) + #self.marker + (k and 4 or 0))
  end
  return math.min(w, max_w or math.huge), math.min(math.max(1, #self.items), max_h or math.huge)
end

function Menu:activate(index)
  local item = self.items[index]
  if not item then return end
  local action = self:action_of(item)
  if action then action(item, index) end
  if self.on_select then self.on_select(item, index) end
  self:invalidate()
end

function Menu:on_key(event)
  local n = #self.items
  if n == 0 then return false end
  if event.key == "up" then
    self.selected = math.max(1, self.selected - 1)
  elseif event.key == "down" then
    self.selected = math.min(n, self.selected + 1)
  elseif event.key == "home" then
    self.selected = 1
  elseif event.key == "end" then
    self.selected = n
  elseif event.key == "enter" then
    self:activate(self.selected)
  elseif event.text and #event.text == 1 then
    local hotkey = event.text:lower()
    for i, item in ipairs(self.items) do
      local k = self:key_of(item)
      if k and k:lower() == hotkey then
        self.selected = i
        self:activate(i)
        return true
      end
    end
    return false
  else
    return false
  end
  self:invalidate()
  return true
end

function Menu:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    local idx = event.y - self.y + 1
    if self.items[idx] then
      self.selected = idx
      self:activate(idx)
    end
    return true
  end
  return false
end

function Menu:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  for i = 1, math.min(#self.items, self.h) do
    local item = self.items[i]
    local is_sel = i == self.selected
    local st = self:style_of(is_sel and "menu_selected" or "menu")
    local prefix = is_sel and self.marker or string.rep(" ", #self.marker)
    local hotkey = self:key_of(item)
    local text = self:label(item)
    local line = prefix .. text
    if hotkey then line = line .. "  (" .. hotkey .. ")" end
    screen:print(self.x, self.y + i - 1, unicode.fit(line, self.w), st)
  end
end

return Menu
