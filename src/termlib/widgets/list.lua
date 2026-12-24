-- TermLib: scrollable selectable list.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local List = Widget.extend()
List.__name = "List"

function List:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.items = opts.items or {}
  self.selected = opts.selected or 1
  self.offset = 1
  self.on_select = opts.on_select
  self.on_change = opts.on_change
  self.on_key_cb = opts.on_key
  self.focusable = true
  self.marker = opts.marker or "> "
  self.empty_text = opts.empty_text or ""
end

function List:item_text(item)
  if type(item) == "table" then return item.text or item.label or tostring(item) end
  return tostring(item)
end

function List:item_style(item)
  if type(item) == "table" then return item.style end
  return nil
end

function List:count()
  return #self.items
end

function List:set_items(items)
  self.items = items or {}
  self.selected = math.max(1, math.min(self.selected, self:count()))
  self.offset = math.max(1, math.min(self.offset, self.selected))
  self:invalidate()
end

function List:select(index, notify)
  if self:count() == 0 then return end
  self.selected = math.max(1, math.min(self:count(), index))
  if notify and self.on_change then self.on_change(self.items[self.selected], self.selected) end
  self:invalidate()
end

function List:preferred_size(max_w, max_h)
  local w = 0
  for _, item in ipairs(self.items) do
    w = math.max(w, unicode.strwidth(self:item_text(item)) + #self.marker)
  end
  local h = math.max(1, self:count())
  return math.min(w, max_w or math.huge), math.min(h, max_h or math.huge)
end

function List:on_key(event)
  local n = self:count()
  if n == 0 then return false end
  if event.key == "up" then
    self:select(self.selected - 1, true)
  elseif event.key == "down" then
    self:select(self.selected + 1, true)
  elseif event.key == "pageup" then
    self:select(self.selected - math.max(1, self.h), true)
  elseif event.key == "pagedown" then
    self:select(self.selected + math.max(1, self.h), true)
  elseif event.key == "home" then
    self:select(1, true)
  elseif event.key == "end" then
    self:select(n, true)
  elseif event.key == "enter" then
    if self.on_select then self.on_select(self.items[self.selected], self.selected) end
  else
    if self.on_key_cb then return self.on_key_cb(event, self) end
    return false
  end
  return true
end

function List:on_mouse(event)
  if event.button == "wheel_up" then
    self:select(self.selected - 1, true)
    return true
  elseif event.button == "wheel_down" then
    self:select(self.selected + 1, true)
    return true
  elseif event.button == "left" and event.action == "press" then
    local idx = self.offset + (event.y - self.y)
    if idx >= 1 and idx <= self:count() then
      self:select(idx, true)
      if self.on_select then self.on_select(self.items[idx], idx) end
    end
    return true
  end
  return false
end

function List:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local n = self:count()
  if n == 0 then
    if self.empty_text ~= "" then
      screen:print(self.x, self.y, unicode.truncate(self.empty_text, self.w), self:style_of("muted"))
    end
    return
  end

  if self.selected < self.offset then self.offset = self.selected end
  if self.selected >= self.offset + self.h then self.offset = self.selected - self.h + 1 end
  self.offset = math.max(1, math.min(self.offset, math.max(1, n - self.h + 1)))

  local blank_prefix = string.rep(" ", unicode.strwidth(self.marker))
  local plain_style = self:style_of("list")
  local sel_focused = self:style_of("list_selected_focused")
  local sel_style = self:style_of("list_selected")
  for i = 0, self.h - 1 do
    local idx = self.offset + i
    local item = self.items[idx]
    if not item then break end
    local is_sel = idx == self.selected
    local st = self:item_style(item)
      or (is_sel and (self.focused and sel_focused or sel_style) or plain_style)
    local prefix = is_sel and self.marker or blank_prefix
    -- Items are one physical row: untrusted text is made visible, never
    -- forwarded as terminal control sequences.
    local text = unicode.fit(prefix .. unicode.sanitize(self:item_text(item)), self.w)
    screen:print(self.x, self.y + i, text, st)
  end
end

return List
