-- TermLib: Tabs container.
-- tabs = { { title = "One", content = widget }, ... }
-- Left/Right (or Home/End) switch tabs while the tab bar has focus.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Tabs = Widget.extend()
Tabs.__name = "Tabs"

function Tabs:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.tabs = {}
  self.active = opts.active or 1
  self.focusable = true
  for _, item in ipairs(opts.tabs or {}) do
    if type(item) == "string" then
      self:add_tab(item)
    else
      self:add_tab(item.title or "", item.content or item.page)
    end
  end
end

function Tabs:add_tab(title, page)
  if page then self:add(page) end
  self.tabs[#self.tabs + 1] = { title = title, page = page }
  if page then page.visible = (#self.tabs == self.active) end
  self:invalidate()
  return page
end

function Tabs:set_active(index)
  if #self.tabs == 0 then return end
  index = math.max(1, math.min(#self.tabs, index))
  self.active = index
  for i, tab in ipairs(self.tabs) do
    if tab.page then tab.page.visible = (i == index) end
  end
  if self.app then self.app:refresh_focusables() end
  self:layout_children()
  self:invalidate()
end

function Tabs:active_tab()
  return self.tabs[self.active]
end

--- Remove a tab by index. With opts.keep the page is detached from the tabs
-- but not destroyed (a dock can show it again elsewhere).
function Tabs:remove_tab(index, opts)
  local tab = self.tabs[index]
  if not tab then return end
  if tab.page and not (opts and opts.keep) then tab.page:destroy() end
  if opts and opts.keep and tab.page then
    tab.page.visible = false
    self:remove(tab.page)
  end
  table.remove(self.tabs, index)
  if self.active > #self.tabs then self.active = math.max(1, #self.tabs) end
  for i, item in ipairs(self.tabs) do
    if item.page then item.page.visible = (i == self.active) end
  end
  if self.app then self.app:refresh_focusables() end
  self:layout_children()
  self:invalidate()
end

function Tabs:layout_children()
  if self.w == 0 or self.h == 0 then return end
  local page_h = math.max(0, self.h - 1)
  for i, tab in ipairs(self.tabs) do
    if tab.page and i == self.active then
      tab.page:layout{ x = self.x, y = self.y + 1, w = self.w, h = page_h }
    elseif tab.page then
      tab.page:layout{ x = self.x, y = self.y + 1, w = self.w, h = 0 }
    end
  end
end

function Tabs:preferred_size(max_w, max_h)
  local bar = 0
  for _, tab in ipairs(self.tabs) do
    bar = bar + unicode.strwidth(tab.title) + 3
  end
  local page_w, page_h = 0, 0
  local active = self:active_tab()
  if active and active.page then
    page_w, page_h = active.page:preferred_size(max_w, (max_h or math.huge) - 1)
  end
  return math.min(math.max(bar, page_w), max_w or math.huge),
         math.min(page_h + 1, max_h or math.huge)
end

function Tabs:on_key(event)
  local n = #self.tabs
  if n == 0 then return false end
  if event.key == "left" then
    self:set_active((self.active - 2) % n + 1)
  elseif event.key == "right" then
    self:set_active(self.active % n + 1)
  elseif event.key == "home" then
    self:set_active(1)
  elseif event.key == "end" then
    self:set_active(n)
  else
    return false
  end
  return true
end

function Tabs:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  local x = self.x
  local normal = self:style_of("tab")
  local active_style = self:style_of("tab_active")
  for i, tab in ipairs(self.tabs) do
    local title = " " .. tab.title .. " "
    local st = i == self.active and active_style or normal
    if x <= self.x + self.w - 1 then
      screen:print(x, self.y, unicode.truncate(title, self.x + self.w - x), st)
      x = x + unicode.strwidth(title)
    end
  end
  local active = self:active_tab()
  if active and active.page then active.page:draw(screen) end
  screen:pop_clip()
end

return Tabs
