-- TermLib: checkbox. Space or Enter toggles it.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Checkbox = Widget.extend()
Checkbox.__name = "Checkbox"

function Checkbox:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.label = opts.label or opts.text or ""
  self.checked = opts.checked or false
  self.on_toggle = opts.on_toggle
  self.focusable = true
end

function Checkbox:toggle()
  self.checked = not self.checked
  if self.on_toggle then self.on_toggle(self.checked, self) end
  self:invalidate()
end

function Checkbox:preferred_size(max_w, max_h)
  return math.min(unicode.strwidth(self.label) + 4, max_w or math.huge), 1
end

function Checkbox:on_key(event)
  if event.key == "space" or event.key == "enter" then
    self:toggle()
    return true
  end
  return false
end

function Checkbox:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    self:toggle()
    return true
  end
  return false
end

function Checkbox:draw(screen)
  if self.w <= 0 then return end
  local st = self:style_of(self.focused and "button_focused" or "checkbox")
  local mark = self.checked and "x" or " "
  local line = "[" .. mark .. "] " .. self.label
  screen:print(self.x, self.y, unicode.truncate(line, self.w), st)
end

return Checkbox
