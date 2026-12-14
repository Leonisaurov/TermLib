-- TermLib: Notifications - a small toast stack with expiry.
--
--   local notifications = tui.notifications{ max_items = 3, timeout = 3000 }
--   header:add(notifications)
--   notifications:notify("saved", "success")
--   notifications:notify("query failed", "error", 8000)
--
-- Levels are marked by a symbol and a style (never color alone). Expiry is
-- driven by one repeating app timer owned by the widget; detaching cancels it.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Notifications = Widget.extend()
Notifications.__name = "Notifications"

local SYMBOLS = { info = "·", success = "✓", warning = "!", error = "✗" }
local TICK_MS = 250

function Notifications:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.items = {}
  self.max_items = opts.max_items or 3
  self.default_timeout = opts.timeout or 3000
  self.symbols = opts.symbols or SYMBOLS
end

function Notifications:on_mount()
  if self.timer then return end
  self.timer = self.app:every(TICK_MS, function() self:_tick() end)
  self:own(function()
    if self.app and self.timer then self.app:cancel(self.timer) end
    self.timer = nil
  end)
end

function Notifications:_tick()
  local changed = false
  for i = #self.items, 1, -1 do
    local item = self.items[i]
    item.remaining = item.remaining - TICK_MS
    if item.remaining <= 0 then
      table.remove(self.items, i)
      changed = true
    end
  end
  if changed then self:invalidate() end
end

--- Push a message. level: info (default), success, warning, error.
function Notifications:notify(message, level, timeout)
  level = level or "info"
  if not self.symbols[level] then level = "info" end
  self.items[#self.items + 1] = {
    message = tostring(message),
    level = level,
    remaining = timeout or self.default_timeout,
  }
  while #self.items > self.max_items do table.remove(self.items, 1) end
  self:invalidate()
  return self.items[#self.items]
end

function Notifications:clear()
  self.items = {}
  self:invalidate()
end

function Notifications:count()
  return #self.items
end

function Notifications:preferred_size(max_w, max_h)
  local w = 0
  for _, item in ipairs(self.items) do
    w = math.max(w, unicode.strwidth(item.message) + 3)
  end
  return math.min(w, max_w or math.huge), math.min(math.max(1, #self.items), max_h or math.huge)
end

function Notifications:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local first = math.max(1, #self.items - self.h + 1)
  for i = first, #self.items do
    local item = self.items[i]
    local y = self.y + (i - first)
    local symbol = self.symbols[item.level] or "·"
    local line = symbol .. " " .. item.message
    screen:print(self.x, y, unicode.fit(line, self.w), self:style_of("notification_" .. item.level))
  end
end

return Notifications
