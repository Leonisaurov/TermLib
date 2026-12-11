-- TermLib: Select - a dropdown. Arrows cycle options; Enter/Space opens the
-- full list in a popup layer when attached to an app.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Select = Widget.extend()
Select.__name = "Select"

local function normalize(options)
  local out = {}
  for _, option in ipairs(options or {}) do
    if type(option) == "table" then
      local text = option.text or option.label or tostring(option.value)
      out[#out + 1] = { text = text, value = option.value ~= nil and option.value or text }
    else
      out[#out + 1] = { text = tostring(option), value = option }
    end
  end
  return out
end

function Select:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.options = normalize(opts.options)
  self.selected = opts.selected or 1
  self.placeholder = opts.placeholder or "Select..."
  self.on_change = opts.on_change
  self.focusable = true
  self.popup = nil
end

function Select:current()
  return self.options[self.selected]
end

function Select:value()
  local current = self:current()
  return current and current.value or nil
end

function Select:set_options(options)
  self.options = normalize(options)
  self.selected = math.max(1, math.min(self.selected, #self.options))
  self:invalidate()
end

function Select:_select(index, notify)
  if #self.options == 0 then return end
  index = math.max(1, math.min(#self.options, index))
  local changed = index ~= self.selected
  self.selected = index
  if changed and notify and self.on_change then
    local current = self:current()
    self.on_change(current.value, index, current)
  end
  self:invalidate()
end

--- Open the option list as a popup layer.
function Select:open()
  if not self.app or self.popup or #self.options == 0 then return nil end
  local List = require("termlib.widgets.list")
  local Popup = require("termlib.widgets.popup")

  local texts = {}
  for i, option in ipairs(self.options) do texts[i] = option.text end
  local list = List.new{ items = texts, selected = self.selected }
  local popup
  list.on_select = function(_, index)
    self:_select(index, true)
    if popup then popup:close() end
  end
  list.on_key = function(event)
    if event.key == "escape" then
      if popup then popup:close() end
      return true
    end
    return false
  end

  local height = math.min(#self.options, 10)
  popup = Popup.new{
    x = self.x,
    y = self.y + 1,
    w = math.max(self.w, 12),
    h = height,
    child = list,
  }
  self.popup = popup
  self.app:push_layer(popup)
  return popup
end

function Select:preferred_size(max_w, max_h)
  local w = unicode.strwidth(self.placeholder) + 6
  for _, option in ipairs(self.options) do
    w = math.max(w, unicode.strwidth(option.text) + 6)
  end
  return math.min(w, max_w or math.huge), 1
end

function Select:on_key(event)
  if #self.options == 0 then return false end
  if event.key == "up" then
    self:_select((self.selected - 2) % #self.options + 1, true)
  elseif event.key == "down" then
    self:_select(self.selected % #self.options + 1, true)
  elseif event.key == "home" then
    self:_select(1, true)
  elseif event.key == "end" then
    self:_select(#self.options, true)
  elseif event.key == "enter" or event.key == "space" then
    self:open()
  else
    return false
  end
  return true
end

function Select:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    self:open()
    return true
  end
  return false
end

function Select:draw(screen)
  if self.w <= 0 then return end
  local current = self:current()
  local text = current and current.text or self.placeholder
  local line = "[ " .. text .. " ▾ ]"
  local role = self.focused and "select_focused" or "select"
  screen:print(self.x, self.y, unicode.fit(line, self.w), self:style_of(role))
end

return Select
