-- TermLib: Slider. Arrows/Home/End adjust, mouse click and drag supported.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Slider = Widget.extend()
Slider.__name = "Slider"

function Slider:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.min = opts.min or 0
  self.max = opts.max or 100
  self.step = opts.step or 1
  self.value = opts.value or self.min
  self.on_change = opts.on_change
  self.show_value = opts.show_value ~= false
  self.focusable = true
  self:_clamp()
end

function Slider:_clamp()
  local v = math.max(self.min, math.min(self.max, self.value))
  if self.step and self.step > 0 then
    v = self.min + math.floor((v - self.min) / self.step + 0.5) * self.step
    v = math.max(self.min, math.min(self.max, v))
  end
  self.value = v
end

--- Set the value (clamped and snapped); notifies when it actually changes.
function Slider:set(value, notify)
  local old = self.value
  self.value = value
  self:_clamp()
  if self.value ~= old and notify and self.on_change then
    self.on_change(self.value, self)
  end
  self:invalidate()
end

function Slider:preferred_size(max_w, max_h)
  return math.min(20, max_w or math.huge), 1
end

function Slider:_track_width()
  local suffix = self.show_value and (unicode.strwidth(tostring(self.value)) + 1) or 0
  return math.max(1, self.w - suffix)
end

function Slider:_set_from_x(x)
  local track = self:_track_width()
  local ratio = track > 1 and (x - self.x) / (track - 1) or 0
  ratio = math.max(0, math.min(1, ratio))
  self:set(self.min + ratio * (self.max - self.min), true)
end

function Slider:on_key(event)
  local step = self.step or 1
  local page = math.max(step, math.floor((self.max - self.min) / 10))
  if event.key == "left" then
    self:set(self.value - step, true)
  elseif event.key == "right" then
    self:set(self.value + step, true)
  elseif event.key == "pagedown" then
    self:set(self.value - page, true)
  elseif event.key == "pageup" then
    self:set(self.value + page, true)
  elseif event.key == "home" then
    self:set(self.min, true)
  elseif event.key == "end" then
    self:set(self.max, true)
  else
    return false
  end
  return true
end

function Slider:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    self:_set_from_x(event.x)
    if self.app then self.app:capture_mouse(self) end
    return true
  elseif (event.action == "drag" or event.action == "move") and self.app and self.app.mouse_capture == self then
    self:_set_from_x(event.x)
    return true
  elseif event.action == "release" then
    return true
  end
  return false
end

function Slider:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local track = self:_track_width()
  local ratio = (self.max > self.min) and (self.value - self.min) / (self.max - self.min) or 0
  local knob = math.max(1, math.min(track, math.floor(ratio * (track - 1) + 0.5) + 1))
  local st = self:style_of(self.focused and "slider_focused" or "slider")
  local knob_style = self:style_of("slider_knob")
  for i = 1, track do
    if i == knob then
      screen:set(self.x + i - 1, self.y, "●", knob_style)
    else
      screen:set(self.x + i - 1, self.y, "─", st)
    end
  end
  if self.show_value then
    screen:print(self.x + track, self.y, " " .. tostring(self.value), st)
  end
end

return Slider
