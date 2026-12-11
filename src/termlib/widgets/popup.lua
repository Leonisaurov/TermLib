-- TermLib: Popup - positions a child at absolute screen coordinates inside a
-- layer. Used for dropdowns, context menus, tooltips and floating windows.

local Widget = require("termlib.widget")

local Popup = Widget.extend()
Popup.__name = "Popup"

function Popup:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.anchor = { x = opts.x or 1, y = opts.y or 1 }
  self.desired_w = opts.w
  self.desired_h = opts.h
  self.child = nil
  if opts.child then self:add(opts.child) end
end

function Popup:set_child(child)
  if self.child then self:remove(self.child) end
  self.child = child
  self:add(child)
  return child
end

-- Position the child; the popup itself does not fill the screen.
function Popup:layout(rect)
  local w = math.min(rect.w, self.desired_w or 24)
  local h = math.min(rect.h, self.desired_h or 6)
  local x = math.max(rect.x, math.min(rect.x + rect.w - w, self.anchor.x))
  local y = math.max(rect.y, math.min(rect.y + rect.h - h, self.anchor.y))
  self.x, self.y, self.w, self.h = x, y, w, h
  if self.child then
    self.child:layout{ x = x, y = y, w = w, h = h }
  end
end

function Popup:preferred_size(max_w, max_h)
  if self.child then return self.child:preferred_size(max_w, max_h) end
  return math.min(20, max_w or 20), math.min(3, max_h or 3)
end

function Popup:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  if not self.transparent then
    screen:fill(self.x, self.y, self.w, self.h, " ", self.background or "")
  end
  if self.child then self.child:draw(screen) end
  screen:pop_clip()
end

--- Close the popup if it is on a layer of an app.
function Popup:close()
  if self.app then self.app:pop_layer(self) end
end

return Popup
