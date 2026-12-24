-- TermLib: VirtualList - a virtualized list backed by a source.
--
--   tui.virtuallist{
--     source = {
--       count = function() return total end,
--       line = function(index) return text end,
--       style = function(index) return nil end,     -- optional
--     },
--     selected = 1,
--     on_change = function(index) ... end,
--     on_select = function(index) ... end,
--   }
--
-- Only the visible lines are requested: a million-line source costs the same
-- as a ten-line one. Lines are truncated to the widget width. The selection
-- marker and the selected-row style are independent of color.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local VirtualList = Widget.extend()
VirtualList.__name = "VirtualList"

local sanitize = unicode.sanitize

function VirtualList:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.source = opts.source or { count = function() return 0 end, line = function() return "" end }
  self.selected = opts.selected or 1
  self.offset = 1
  self.on_select = opts.on_select
  self.on_change = opts.on_change
  self.on_key_cb = opts.on_key
  self.marker = opts.marker or "▸ "
  self.empty_text = opts.empty_text or ""
  self.single_line = opts.single_line ~= false
  self.focusable = true
end

function VirtualList:set_source(source, opts)
  self.source = source or { count = function() return 0 end, line = function() return "" end }
  if not (opts and opts.keep_position) then
    self.selected = 1
    self.offset = 1
  end
  self:invalidate()
end

function VirtualList:count()
  local ok, n = pcall(self.source.count, self.source)
  return ok and tonumber(n) or 0
end

function VirtualList:line_entry(index)
  local ok, entry = pcall(self.source.line, index)
  if not ok or entry == nil then return "" end
  return entry
end

function VirtualList:line_text(index, entry)
  if entry == nil then entry = self:line_entry(index) end
  if type(entry) == "table" then entry = entry.text or "" end
  if self.single_line then return sanitize(entry) end
  return tostring(entry)
end

function VirtualList:line_style(index)
  if not self.source.style then return nil end
  local ok, st = pcall(self.source.style, index)
  if ok then return st end
  return nil
end

function VirtualList:visible_rows()
  return math.max(0, self.h)
end

function VirtualList:select(index, notify)
  local n = self:count()
  if n == 0 then return end
  self.selected = math.max(1, math.min(n, index))
  if notify and self.on_change then self.on_change(self.selected) end
  self:invalidate()
end

--- Scroll so that index is visible without changing the selection.
function VirtualList:scroll_to(index)
  self.offset = math.max(1, math.min(self.offset, index))
  self:invalidate()
end

function VirtualList:on_key(event)
  local n = self:count()
  if n == 0 then return false end
  local page = math.max(1, self:visible_rows())
  if event.key == "up" then
    self:select(self.selected - 1, true)
  elseif event.key == "down" then
    self:select(self.selected + 1, true)
  elseif event.key == "pageup" then
    self:select(self.selected - page, true)
  elseif event.key == "pagedown" then
    self:select(self.selected + page, true)
  elseif event.key == "home" then
    self:select(1, true)
  elseif event.key == "end" then
    self:select(n, true)
  elseif event.key == "enter" then
    if self.on_select then self.on_select(self.selected) end
    return true
  else
    if self.on_key_cb then return self.on_key_cb(event, self) end
    return false
  end
  self:invalidate()
  return true
end

function VirtualList:on_mouse(event)
  local n = self:count()
  if event.button == "wheel_up" then
    self:select(self.selected - 1, true)
    return true
  elseif event.button == "wheel_down" then
    self:select(self.selected + 1, true)
    return true
  elseif event.button == "left" and event.action == "press" then
    local idx = self.offset + (event.y - self.y)
    if idx >= 1 and idx <= n then
      self:select(idx)
      if self.on_select then self.on_select(idx) end
    end
    return true
  end
  return false
end

function VirtualList:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local n = self:count()
  if n == 0 then
    if self.empty_text ~= "" then
      screen:print(self.x, self.y, unicode.truncate(self.empty_text, self.w), self:style_of("muted"))
    end
    return
  end
  local visible = self:visible_rows()
  if self.selected < self.offset then self.offset = self.selected end
  if self.selected >= self.offset + visible then self.offset = self.selected - visible + 1 end
  self.offset = math.max(1, math.min(self.offset, math.max(1, n - visible + 1)))

  local marker_width = unicode.strwidth(self.marker)
  local blank_prefix = string.rep(" ", marker_width)
  local plain_style = self:style_of("list")
  local sel_focused = self:style_of("list_selected_focused")
  local sel_style = self:style_of("list_selected")
  for i = 0, visible - 1 do
    local index = self.offset + i
    if index > n then break end
    local is_sel = index == self.selected
    local role_style = is_sel and (self.focused and sel_focused or sel_style) or plain_style
    local prefix = is_sel and self.marker or blank_prefix
    local entry = self:line_entry(index)
    local st = self:line_style(index) or role_style
    local y = self.y + i
    if type(entry) == "table" and entry.segments then
      -- Styled spans: the app can highlight matches without splitting the line.
      local x = self.x
      screen:print(x, y, prefix, st)
      x = x + marker_width
      for _, segment in ipairs(entry.segments) do
        if x >= self.x + self.w then break end
        local segment_text = segment.text or ""
        -- Styled spans are app-provided text too: never let log content emit
        -- terminal control sequences through the segment path.
        if self.single_line then segment_text = sanitize(segment_text) end
        local text = unicode.truncate(segment_text, self.x + self.w - x)
        if text ~= "" then
          screen:print(x, y, text, segment.style or st)
          x = x + unicode.strwidth(text)
        end
      end
    else
      screen:print(self.x, y, unicode.fit(prefix .. self:line_text(index, entry), self.w), st)
    end
  end
end

return VirtualList
