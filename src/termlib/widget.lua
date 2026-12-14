-- TermLib: widget base class.
-- Widgets form a tree. The application drives layout(), draw(screen) and
-- handle(event). Events bubble from the focused widget up to the root.

local Widget = {}
Widget.__index = Widget
Widget.__name = "Widget"

--- Release one owned resource: a function is called, a table is asked for
-- its dispose/close/cancel/stop method (in that order).
local function release_resource(resource)
  if type(resource) == "function" then return resource() end
  if type(resource) == "table" then
    for _, method in ipairs({ "dispose", "close", "cancel", "stop" }) do
      if type(resource[method]) == "function" then return resource[method](resource) end
    end
  end
end
Widget.release_resource = release_resource

--- Create a subclass of base (defaults to Widget).
function Widget.extend(base)
  base = base or Widget
  local cls = setmetatable({ __name = "Widget" }, { __index = base })
  cls.__index = cls
  cls.super = base
  cls.extend = Widget.extend
  cls.new = function(opts)
    local self = setmetatable({}, cls)
    self:init(opts)
    return self
  end
  return cls
end

function Widget:init(opts)
  opts = opts or {}
  self.x, self.y, self.w, self.h = 1, 1, 0, 0
  self.children = {}
  self.parent = nil
  self.app = nil
  self.visible = opts.visible ~= false
  self.enabled = opts.enabled ~= false
  self.focusable = opts.focusable or false
  self.focused = false
  self.flex = opts.flex or 0
  self.align = opts.align
  self.id = opts.id
  self.style = opts.style
  self.width = opts.width
  self.height = opts.height
  self.min_width = opts.min_width
  self.max_width = opts.max_width
  self.min_height = opts.min_height
  self.max_height = opts.max_height
  self.grid_row = opts.grid_row
  self.grid_col = opts.grid_col
  return self
end

--- Clamp a dimension of this widget between its min/max specs.
function Widget:constrain(axis, value, available)
  local size = require("termlib.size")
  if axis == "width" then
    return size.clamp(value, self.min_width, self.max_width, available)
  end
  return size.clamp(value, self.min_height, self.max_height, available)
end

--- Attach the widget tree to an application (propagates to children).
function Widget:attach(app)
  self.app = app
  if not self._mounted then
    self._mounted = true
    self:on_mount()
  end
  for _, child in ipairs(self.children) do child:attach(app) end
end

--- Detach from the application: runs on_unmount and releases everything the
-- widget owns (effects, timers, processes registered with own()), in reverse
-- registration order. Releasing is idempotent: a second detach does nothing.
-- A failing release does not prevent the others; the first error is raised
-- after the tree is fully detached.
function Widget:detach()
  self:on_unmount()
  self._mounted = false
  local owned = self._owned
  self._owned = nil
  local first_error
  if owned then
    for index = #owned, 1, -1 do
      local ok, err = pcall(release_resource, owned[index])
      if not ok and not first_error then first_error = err end
    end
  end
  for _, child in ipairs(self.children) do child:detach() end
  self.app = nil
  if first_error then error(first_error, 0) end
end

--- Remove this widget from its parent (if any) and release everything it
-- owns. Use it instead of remove() when the widget is discarded.
function Widget:destroy()
  if self.parent then self.parent:remove(self) end
  self:detach()
end

--- Lifecycle hooks (override in subclasses).
function Widget:on_mount() end
function Widget:on_unmount() end

--- Register a resource owned by this widget: a function called on detach, or
-- a table with dispose/close/cancel/stop. Returns the resource, so
-- `local id = widget:own(app:every(100, tick))` keeps the timer id.
function Widget:own(resource)
  self._owned = self._owned or {}
  self._owned[#self._owned + 1] = resource
  return resource
end

--- Register a reactive effect owned by this widget (disposed on detach).
function Widget:effect(fn)
  local dispose = require("termlib.reactive").effect(fn)
  return self:own(dispose)
end

--- Bind a signal (or getter) to an apply function, re-running on change.
-- The apply callback receives (value, widget) and should update the widget;
-- the app repaints the widget's region afterwards.
function Widget:bind(source, apply)
  return self:effect(function()
    local value = type(source) == "function" and source() or source.get()
    apply(value, self)
    self:invalidate()
  end)
end

function Widget:add(child)
  child.parent = self
  self.children[#self.children + 1] = child
  if self.app then child:attach(self.app) end
  self:invalidate()
  if self.app then self.app:refresh_focusables() end
  return child
end

function Widget:remove(child)
  for i = #self.children, 1, -1 do
    if self.children[i] == child then table.remove(self.children, i) end
  end
  child.parent = nil
  self:invalidate()
  return child
end

--- Remove every child. With destroy=true each child is detached first, so its
-- owned resources are released (clear() alone keeps the old behavior).
function Widget:clear(destroy)
  for _, child in ipairs(self.children) do
    child.parent = nil
    if destroy then child:detach() end
  end
  self.children = {}
  self:invalidate()
end

--- Mark the application for redraw (region-aware when the widget has bounds).
function Widget:invalidate()
  if not self.app then return end
  if self.x and self.y and self.w and self.h and self.w > 0 and self.h > 0 then
    self.app:invalidate_rect(self.x, self.y, self.w, self.h)
  else
    self.app:invalidate()
  end
end

--- Resolve a style: explicit value, else the application theme, else default.
function Widget:style_of(name, explicit)
  if explicit ~= nil then return explicit end
  local theme = self.app and self.app.theme
  if theme and theme[name] then return theme[name] end
  return require("termlib.theme").get(name)
end

function Widget:contains(x, y)
  return self.visible and x >= self.x and x < self.x + self.w
     and y >= self.y and y < self.y + self.h
end

--- Deepest visible widget at screen position (x, y), or nil.
function Widget:find_at(x, y)
  if not self:contains(x, y) then return nil end
  for i = #self.children, 1, -1 do
    local hit = self.children[i]:find_at(x, y)
    if hit then return hit end
  end
  return self
end

--- Append focusable widgets in tree order.
function Widget:collect_focusables(list)
  if not self.visible then return end
  if self.focusable and self.enabled then list[#list + 1] = self end
  for _, child in ipairs(self.children) do child:collect_focusables(list) end
end

--- Event entry point: the widget handles it, otherwise it bubbles to parent.
function Widget:handle(event)
  if not self.visible then return false end
  if self:on_event(event) then return true end
  if self.parent then return self.parent:handle(event) end
  return false
end

--- Override in subclasses. Default routing by event type.
function Widget:on_event(event)
  if event.type == "key" then return self:on_key(event) end
  if event.type == "mouse" then return self:on_mouse(event) end
  if event.type == "paste" then return self:on_paste(event) end
  return false
end

function Widget:on_key(event) return false end
function Widget:on_mouse(event) return false end
function Widget:on_paste(event) return false end

--- Capture-phase hook: called on ancestors before the target handles an
-- event. Return true to stop propagation.
function Widget:on_capture(event) return false end

--- Preferred size inside a max box. Containers override this.
function Widget:preferred_size(max_w, max_h)
  return 1, 1
end

--- Assign bounds and lay out children.
function Widget:layout(rect)
  self.x, self.y = rect.x, rect.y
  self.w, self.h = math.max(0, rect.w), math.max(0, rect.h)
  if self.layout_children then self:layout_children() end
end

--- True when the widget intersects the screen clip rectangle (if any).
function Widget:in_clip(screen)
  local clip = screen.clip_rect and screen:clip_rect()
  if not clip then return true end
  return not (self.x > clip.x + clip.w - 1 or self.x + self.w - 1 < clip.x
    or self.y > clip.y + clip.h - 1 or self.y + self.h - 1 < clip.y)
end

--- Move this widget and its subtree by (dx, dy) without a full relayout.
function Widget:translate(dx, dy)
  self.x = self.x + dx
  self.y = self.y + dy
  for _, child in ipairs(self.children) do child:translate(dx, dy) end
end

function Widget:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  for _, child in ipairs(self.children) do
    if child.visible and child:in_clip(screen) then child:draw(screen) end
  end
  screen:pop_clip()
end

function Widget:focused_in_tree()
  if self.focused then return self end
  for _, child in ipairs(self.children) do
    local f = child:focused_in_tree()
    if f then return f end
  end
  return nil
end

return Widget
