-- TermLib: Button widget. Focusable; Enter/Space or a left click activates it.

local Widget = require("termlib.widget")
local wcwidth = require("termlib.wcwidth")

local Button = Widget.extend()
Button.__name = "Button"

function Button:init(opts)
  if type(opts) == "string" then opts = { text = opts } end
  opts = opts or {}
  self.super.init(self, opts)
  self.text = opts.text or "Button"
  self.on_click = opts.on_click
  self.focusable = true
end

function Button:preferred_size(max_w, max_h)
  return math.min(wcwidth.strwidth(self.text) + 4, max_w or math.huge), 1
end

function Button:activate()
  if self.on_click then self.on_click(self) end
  self:invalidate()
end

function Button:on_key(event)
  if event.key == "enter" or event.key == "space" then
    self:activate()
    return true
  end
  return false
end

function Button:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    self:activate()
    return true
  end
  return false
end

function Button:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local role = self.focused and "button_focused" or "button"
  local st = self:style_of(role, self.style)
  local label = "[ " .. self.text .. " ]"
  label = wcwidth.truncate(label, self.w)
  local x = self.x + math.max(0, math.floor((self.w - wcwidth.strwidth(label)) / 2))
  screen:print(x, self.y, label, st)
end

return Button
