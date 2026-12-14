-- TermLib: Dock - dockable panels arranged in four areas.
--
--   local dock = tui.dock{
--     left = 30, bottom = 8,        -- fixed sizes; 0 hides the area
--     panels = {
--       { id = "objects", title = "Objects", area = "left", widget = tree },
--       { id = "data", title = "Data", area = "center", widget = grid },
--       { id = "query", title = "Query", area = "center", widget = editor },
--       { id = "messages", title = "Messages", area = "bottom", widget = list },
--     },
--   }
--   dock:show("query") / dock:hide("query") / dock:toggle("query")
--   dock:focus("query")          -- activate its tab and focus its first widget
--   dock:resize("left", 4)       -- grow or shrink an area (bounded)
--
-- Each area is a Tabs widget, so panels are switched with the usual tab keys.
-- Hidden panels keep their state: the page is detached from the tab bar but
-- never destroyed.

local Widget = require("termlib.widget")
local Tabs = require("termlib.widgets.tabs")

local Dock = Widget.extend()
Dock.__name = "Dock"

local AREAS = { "left", "right", "bottom", "center" }

function Dock:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.min_size = opts.min_size or 10
  self.panels = {}
  self.areas = {}
  for _, name in ipairs(AREAS) do
    local tabs = Tabs.new{ focusable = true }
    self:add(tabs)
    self.areas[name] = {
      name = name,
      tabs = tabs,
      size = name == "center" and 0 or (opts[name] or 0),
    }
  end
  for _, spec in ipairs(opts.panels or {}) do self:add_panel(spec) end
end

function Dock:add_panel(spec)
  local area = self.areas[spec.area or "center"]
  if not area then return nil, "unknown area" end
  local panel = {
    id = spec.id,
    title = spec.title or spec.id,
    area = area.name,
    page = spec.widget,
    visible = false,
  }
  self.panels[spec.id] = panel
  if spec.visible ~= false then self:show(spec.id) end
  return panel
end

function Dock:panel(id)
  return self.panels[id]
end

function Dock:_tab_index(area, page)
  for i, tab in ipairs(area.tabs.tabs) do
    if tab.page == page then return i end
  end
end

function Dock:show(id)
  local panel = self.panels[id]
  if not panel or panel.visible then return false end
  local area = self.areas[panel.area]
  if area.name ~= "center" and area.size == 0 then area.size = self.min_size end
  area.tabs:add_tab(panel.title, panel.page)
  area.tabs:set_active(#area.tabs.tabs)
  panel.visible = true
  self:layout_children()
  self:invalidate()
  return true
end

function Dock:hide(id)
  local panel = self.panels[id]
  if not panel or not panel.visible then return false end
  local area = self.areas[panel.area]
  local index = self:_tab_index(area, panel.page)
  if index then area.tabs:remove_tab(index, { keep = true }) end
  panel.visible = false
  self:invalidate()
  return true
end

function Dock:toggle(id)
  local panel = self.panels[id]
  if not panel then return false end
  return panel.visible and self:hide(id) or self:show(id)
end

--- Activate the panel's tab and focus its first focusable widget.
function Dock:focus(id)
  local panel = self.panels[id]
  if not panel then return false end
  if not panel.visible then self:show(id) end
  local area = self.areas[panel.area]
  local index = self:_tab_index(area, panel.page)
  if index then area.tabs:set_active(index) end
  if self.app then
    local list = {}
    panel.page:collect_focusables(list)
    self.app:focus_widget(list[1] or area.tabs)
  end
  return true
end

function Dock:resize(area_name, delta)
  local area = self.areas[area_name]
  if not area or area_name == "center" then return end
  local limit = area_name == "bottom" and self.h or self.w
  area.size = math.max(0, math.min(math.max(0, limit - self.min_size), area.size + delta))
  self:layout_children()
  self:invalidate()
end

function Dock:area_size(area_name)
  return self.areas[area_name] and self.areas[area_name].size or 0
end

function Dock:layout_children()
  if self.w <= 0 or self.h <= 0 then return end
  local bottom_h = math.min(self.h, self.areas.bottom.size)
  local top_h = self.h - bottom_h
  local left_w = math.min(self.w, self.areas.left.size)
  local right_w = math.min(self.w - left_w, self.areas.right.size)
  local center_w = self.w - left_w - right_w
  self.areas.left.tabs:layout{ x = self.x, y = self.y, w = left_w, h = top_h }
  self.areas.right.tabs:layout{ x = self.x + left_w + center_w, y = self.y, w = right_w, h = top_h }
  self.areas.center.tabs:layout{ x = self.x + left_w, y = self.y, w = center_w, h = top_h }
  self.areas.bottom.tabs:layout{ x = self.x, y = self.y + top_h, w = self.w, h = bottom_h }
end

function Dock:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  for _, name in ipairs(AREAS) do
    local area = self.areas[name]
    if area.size > 0 or name == "center" then
      if area.tabs:in_clip(screen) then area.tabs:draw(screen) end
    end
  end
  screen:pop_clip()
end

return Dock
