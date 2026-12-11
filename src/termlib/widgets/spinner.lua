-- TermLib: animated spinner. Registers a repeating timer when attached.

local Widget = require("termlib.widget")

local Spinner = Widget.extend()
Spinner.__name = "Spinner"

local DEFAULT_FRAMES = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

function Spinner:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.frames = opts.frames or DEFAULT_FRAMES
  self.interval = opts.interval or 100
  self.frame = 1
  self.timer = nil
  self.timer_app = nil
end

function Spinner:attach(app)
  self.super.attach(self, app)
  if self.timer and self.timer_app then
    self.timer_app:cancel(self.timer)
    self.timer = nil
  end
  self.timer_app = app
  local this = self
  self.timer = app:every(self.interval, function()
    this.frame = this.frame % #this.frames + 1
    this:invalidate()
  end)
end

function Spinner:preferred_size(max_w, max_h)
  return math.min(1, max_w or math.huge), 1
end

function Spinner:draw(screen)
  if self.w <= 0 then return end
  screen:print(self.x, self.y, self.frames[self.frame] or "", self:style_of("spinner", self.style))
end

return Spinner
