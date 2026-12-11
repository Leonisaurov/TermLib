-- TermLib: SplitPane with two panes and a draggable divider.
-- direction = "row" (side by side, default) or "column" (stacked).
-- Key controls when focused: arrows move the divider.

local Widget = require("termlib.widget")

local SplitPane = Widget.extend()
SplitPane.__name = "SplitPane"

function SplitPane:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.direction = opts.direction or "row"
  self.ratio = math.max(0.05, math.min(0.95, opts.ratio or 0.5))
  self.min_size = opts.min_size or 3
  self.resizable = opts.resizable ~= false
  self.focusable = true
  self.dragging = false
  self.divider_style = opts.divider_style
  for _, child in ipairs(opts.children or opts.panes or {}) do
    self:add(child)
  end
end

function SplitPane:first() return self.children[1] end
function SplitPane:second() return self.children[2] end

function SplitPane:set_ratio(ratio)
  self.ratio = math.max(0.05, math.min(0.95, ratio))
  self:layout_children()
  self:invalidate()
end

function SplitPane:divider_position()
  local first = self:first()
  if not first then return nil end
  if self.direction == "row" then return first.x + first.w end
  return first.y + first.h
end

function SplitPane:layout_children()
  local first, second = self:first(), self:second()
  if not first then return end
  if not second then
    first:layout{ x = self.x, y = self.y, w = self.w, h = self.h }
    return
  end
  if self.direction == "row" then
    local avail = math.max(0, self.w - 1)
    local fw = math.floor(avail * self.ratio)
    fw = math.max(math.min(self.min_size, avail), math.min(avail - math.min(self.min_size, avail), fw))
    first:layout{ x = self.x, y = self.y, w = fw, h = self.h }
    second:layout{ x = self.x + fw + 1, y = self.y, w = avail - fw, h = self.h }
  else
    local avail = math.max(0, self.h - 1)
    local fh = math.floor(avail * self.ratio)
    fh = math.max(math.min(self.min_size, avail), math.min(avail - math.min(self.min_size, avail), fh))
    first:layout{ x = self.x, y = self.y, w = self.w, h = fh }
    second:layout{ x = self.x, y = self.y + fh + 1, w = self.w, h = avail - fh }
  end
end

function SplitPane:preferred_size(max_w, max_h)
  local first, second = self:first(), self:second()
  local w1, h1 = first and first:preferred_size(max_w, max_h) or 0, 0
  local w2, h2 = second and second:preferred_size(max_w, max_h) or 0, 0
  if self.direction == "row" then
    return math.min(w1 + w2 + 1, max_w or math.huge), math.min(math.max(h1, h2), max_h or math.huge)
  end
  return math.min(math.max(w1, w2), max_w or math.huge), math.min(h1 + h2 + 1, max_h or math.huge)
end

function SplitPane:_update_from_position(x, y)
  if self.direction == "row" then
    local avail = math.max(1, self.w - 1)
    self:set_ratio((x - self.x) / avail)
  else
    local avail = math.max(1, self.h - 1)
    self:set_ratio((y - self.y) / avail)
  end
end

function SplitPane:on_mouse(event)
  if not self.resizable then return false end
  local pos = self:divider_position()
  local on_divider = pos and (
    (self.direction == "row" and event.x == pos)
    or (self.direction == "column" and event.y == pos))

  if event.button == "left" and event.action == "press" and on_divider then
    self.dragging = true
    if self.app then self.app:capture_mouse(self) end
    return true
  elseif self.dragging and (event.action == "drag" or event.action == "move") then
    self:_update_from_position(event.x, event.y)
    return true
  elseif self.dragging and event.action == "release" then
    self.dragging = false
    if self.app then self.app:release_mouse() end
    return true
  end
  return false
end

function SplitPane:on_key(event)
  local step = 1 / math.max(1, self.direction == "row" and self.w or self.h)
  if self.direction == "row" then
    if event.key == "left" then self:set_ratio(self.ratio - step); return true end
    if event.key == "right" then self:set_ratio(self.ratio + step); return true end
  else
    if event.key == "up" then self:set_ratio(self.ratio - step); return true end
    if event.key == "down" then self:set_ratio(self.ratio + step); return true end
  end
  return false
end

function SplitPane:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  local first, second = self:first(), self:second()
  if first then first:draw(screen) end
  if second then second:draw(screen) end
  local pos = self:divider_position()
  if pos and second then
    local st = self:style_of("border", self.divider_style)
    if self.direction == "row" then
      for y = self.y, self.y + self.h - 1 do
        screen:set(pos, y, "│", st)
      end
    else
      for x = self.x, self.x + self.w - 1 do
        screen:set(x, pos, "─", st)
      end
    end
  end
  screen:pop_clip()
end

return SplitPane
