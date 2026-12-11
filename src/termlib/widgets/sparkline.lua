-- TermLib: Sparkline - one-row chart of a numeric series.

local Widget = require("termlib.widget")

local Sparkline = Widget.extend()
Sparkline.__name = "Sparkline"

local DEFAULT_CHARS = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

function Sparkline:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.values = opts.values or {}
  self.min_value = opts.min
  self.max_value = opts.max
  self.chars = opts.chars or DEFAULT_CHARS
  self.label = opts.label
end

function Sparkline:set_values(values)
  self.values = values or {}
  self:invalidate()
end

function Sparkline:push(value)
  self.values[#self.values + 1] = value
  self:invalidate()
end

function Sparkline:preferred_size(max_w, max_h)
  return math.min(math.max(1, #self.values), max_w or math.huge), 1
end

function Sparkline:draw(screen)
  if self.w <= 0 or self.h <= 0 or #self.values == 0 then return end
  local min_v, max_v = self.min_value, self.max_value
  if min_v == nil or max_v == nil then
    local lo, hi = self.values[1], self.values[1]
    for _, v in ipairs(self.values) do
      if v < lo then lo = v end
      if v > hi then hi = v end
    end
    if min_v == nil then min_v = lo end
    if max_v == nil then max_v = hi end
  end
  if max_v == min_v then max_v = min_v + 1 end

  local start_index = math.max(1, #self.values - self.w + 1)
  local st = self:style_of("sparkline", self.style)
  local n = #self.chars
  for i = 0, math.min(self.w, #self.values - start_index + 1) - 1 do
    local v = self.values[start_index + i]
    local ratio = (v - min_v) / (max_v - min_v)
    ratio = math.max(0, math.min(1, ratio))
    local index = math.floor(ratio * (n - 1) + 0.5) + 1
    screen:set(self.x + i, self.y, self.chars[index], st)
  end
end

return Sparkline
