-- TermLib: ScrollView viewport.
-- Holds a single content widget, lays it out at its preferred height and
-- clips/scrolls it. Wheel, arrow/page keys and a scrollbar are supported;
-- the focused child is kept visible automatically.

local Widget = require("termlib.widget")

local ScrollView = Widget.extend()
ScrollView.__name = "ScrollView"

function ScrollView:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.offset_x = opts.offset_x or 0
  self.offset_y = opts.offset_y or 0
  self.show_scrollbar = opts.scrollbar ~= false
  self.focusable = true
  self.content = nil
  self.content_height = 0
  self.content_width = 0
  if opts.content then self:set_content(opts.content) end
end

function ScrollView:set_content(widget)
  if self.content then self.content.parent = nil end
  self.content = widget
  widget.parent = self
  if self.app then widget:attach(self.app) end
  self:invalidate()
  if self.app then self.app:refresh_focusables() end
  if self.w and self.h then self:relayout_content() end
end

-- Adding a child is adding content.
function ScrollView:add(child)
  if not self.content then
    self:set_content(child)
  else
    self.super.add(self, child)
  end
  return child
end

function ScrollView:viewport()
  local sb = (self.show_scrollbar and self.w > 1) and 1 or 0
  return { x = self.x, y = self.y, w = math.max(0, self.w - sb), h = self.h }
end

function ScrollView:max_offset()
  return math.max(0, self.content_height - self.h)
end

function ScrollView:scroll_to(offset)
  offset = math.max(0, math.min(offset, self:max_offset()))
  if offset == self.offset_y then return end
  local delta = offset - self.offset_y
  self.offset_y = offset
  -- shift the already laid-out content instead of relaying the whole subtree
  if self.content then self.content:translate(0, -delta) end
  self:invalidate()
end

function ScrollView:relayout_content()
  if not self.content or self.w == 0 or self.h == 0 then return end
  local vp = self:viewport()
  local pw, ph = self.content:preferred_size(vp.w, math.huge)
  self.content_width = math.max(pw, vp.w)
  self.content_height = math.max(ph, vp.h)
  self.offset_y = math.max(0, math.min(self.offset_y, self:max_offset()))
  self.content:layout{
    x = vp.x - self.offset_x,
    y = vp.y - self.offset_y,
    w = math.max(vp.w, self.content_width),
    h = self.content_height,
  }
end

function ScrollView:layout_children()
  self:relayout_content()
end

function ScrollView:preferred_size(max_w, max_h)
  if not self.content then return math.min(10, max_w or 10), math.min(3, max_h or 3) end
  local pw, ph = self.content:preferred_size(max_w, math.huge)
  return math.min(pw, max_w or pw), math.min(math.max(ph, 1), max_h or ph)
end

function ScrollView:on_key(event)
  if event.key == "up" then
    self:scroll_to(self.offset_y - 1)
  elseif event.key == "down" then
    self:scroll_to(self.offset_y + 1)
  elseif event.key == "pageup" then
    self:scroll_to(self.offset_y - self.h)
  elseif event.key == "pagedown" then
    self:scroll_to(self.offset_y + self.h)
  elseif event.key == "home" then
    self:scroll_to(0)
  elseif event.key == "end" then
    self:scroll_to(self:max_offset())
  else
    return false
  end
  return true
end

function ScrollView:on_mouse(event)
  if event.button == "wheel_up" then
    self:scroll_to(self.offset_y - 3)
    return true
  elseif event.button == "wheel_down" then
    self:scroll_to(self.offset_y + 3)
    return true
  end
  return false
end

function ScrollView:_ensure_focus_visible()
  local focused = self.content and self.content:focused_in_tree()
  if not focused then return end
  local vp = self:viewport()
  local top = focused.y
  local bottom = focused.y + focused.h - 1
  if top < vp.y then
    self:scroll_to(self.offset_y - (vp.y - top))
  elseif bottom > vp.y + vp.h - 1 then
    self:scroll_to(self.offset_y + (bottom - (vp.y + vp.h - 1)))
  end
end

function ScrollView:draw(screen)
  self:_ensure_focus_visible()
  screen:push_clip(self.x, self.y, self.w, self.h)
  if self.content then self.content:draw(screen) end
  if self.show_scrollbar and self.w > 1 and self.content_height > self.h then
    local track = self.h
    local thumb = math.max(1, math.floor(track * track / self.content_height))
    local maxoff = self:max_offset()
    local pos = maxoff > 0 and math.floor((track - thumb) * self.offset_y / maxoff) or 0
    local st = self:style_of("scrollbar")
    for i = 0, track - 1 do
      local ch = (i >= pos and i < pos + thumb) and "█" or "│"
      screen:set(self.x + self.w - 1, self.y + i, ch, st)
    end
  end
  screen:pop_clip()
end

return ScrollView
