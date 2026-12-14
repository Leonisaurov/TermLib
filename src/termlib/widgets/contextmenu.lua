-- TermLib: ContextMenu - a menu opened at a screen position on a layer.
--
--   local menu = tui.contextmenu{ items = {
--     { label = "Open", action = function() ... end },
--     { label = "Copy", key = "c", action = ... },
--   } }
--   menu:open(app, x, y)     -- usually from a right click
--
-- A transparent backdrop fills the layer: a click outside closes the menu
-- instead of reaching the widget underneath. Escape closes it too.

local Widget = require("termlib.widget")
local Menu = require("termlib.widgets.menu")
local Popup = require("termlib.widgets.popup")

local ContextMenu = Widget.extend()
ContextMenu.__name = "ContextMenu"

function ContextMenu:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.on_close = opts.on_close
  self.menu = Menu.new{ items = opts.items or {}, marker = opts.marker }
  self.menu.on_select = function(item, index)
    if self.on_select then self.on_select(item, index) end
    self:close()
  end
  self.popup = Popup.new{ x = 1, y = 1, w = 20, h = 4, child = self.menu }
  self:add(self.popup)
end

function ContextMenu:items()
  return self.menu.items
end

function ContextMenu:set_items(items)
  self.menu.items = items or {}
  self.menu.selected = 1
  self:invalidate()
end

--- Open the menu at screen position (x, y) on a modal layer.
function ContextMenu:open(app, x, y)
  app = app or self.app
  if not app then error("termlib.contextmenu: open(app, x, y) needs an application", 2) end
  self.popup.anchor = { x = x or 1, y = y or 1 }
  local w, h = self.menu:preferred_size(80, 40)
  self.popup.desired_w = math.max(w + 1, 12)
  self.popup.desired_h = math.max(h, 1)
  app:push_layer(self)
  return self
end

function ContextMenu:close()
  if self.app then self.app:pop_layer(self) end
  if self.on_close then self.on_close(self) end
end

function ContextMenu:layout(rect)
  self.x, self.y, self.w, self.h = rect.x, rect.y, rect.w, rect.h
  self.popup:layout(rect)
end

function ContextMenu:on_key(event)
  if event.key == "escape" then
    self:close()
    return true
  end
  return self.menu:on_key(event)
end

function ContextMenu:on_mouse(event)
  if event.button == "left" and event.action == "press" then
    local p = self.popup
    if event.x < p.x or event.x >= p.x + p.w or event.y < p.y or event.y >= p.y + p.h then
      self:close()
      return true
    end
    return self.menu:on_mouse(event)
  end
  return false
end

function ContextMenu:preferred_size(max_w, max_h)
  return 1, 1
end

function ContextMenu:draw(screen)
  self.popup:draw(screen)
end

return ContextMenu
