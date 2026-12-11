-- TermLib: progress bar.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Progress = Widget.extend()
Progress.__name = "Progress"

function Progress:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.value = math.max(0, math.min(1, opts.value or 0))
  self.label = opts.label
  self.show_percent = opts.show_percent ~= false
  self.complete = opts.complete or "█"
  self.empty = opts.empty or "░"
  self.min_width = opts.min_width or 8
end

--- Set progress in 0..1 (values outside are clamped).
function Progress:set(value)
  self.value = math.max(0, math.min(1, value or 0))
  self:invalidate()
end

function Progress:preferred_size(max_w, max_h)
  return math.min(self.min_width, max_w or math.huge), 1
end

function Progress:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  self.value = math.max(0, math.min(1, self.value))
  local suffix = ""
  if self.show_percent then
    suffix = " " .. string.format("%3d%%", math.floor(self.value * 100 + 0.5))
  end
  local prefix = ""
  if self.label then prefix = self.label .. " " end

  local barw = self.w - unicode.strwidth(prefix) - unicode.strwidth(suffix)
  if barw < 1 then
    screen:print(self.x, self.y, unicode.truncate(suffix:gsub("^ ", ""), self.w),
      self:style_of("progress_label"))
    return
  end

  local filled = math.floor(barw * self.value)
  if filled > barw then filled = barw end
  local x = self.x
  if prefix ~= "" then
    screen:print(x, self.y, prefix, self:style_of("progress_label"))
    x = x + unicode.strwidth(prefix)
  end
  for i = 1, barw do
    local ch = i <= filled and self.complete or self.empty
    local st = i <= filled and self:style_of("progress") or self:style_of("progress_track")
    screen:set(x, self.y, ch, st, math.max(1, unicode.strwidth(ch)))
    x = x + 1
  end
  if suffix ~= "" then
    screen:print(x, self.y, suffix, self:style_of("progress_label"))
  end
end

return Progress
