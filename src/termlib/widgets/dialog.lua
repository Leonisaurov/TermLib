-- TermLib: Dialog - a centered modal window on a layer.
--   local dialog = tui.dialog{
--     title = "Confirm",
--     message = "Delete the file?",
--     buttons = { { text = "Delete", on_click = do_it }, { text = "Cancel" } },
--   }
--   dialog:open(app)
-- Escape closes it. Buttons close it unless close = false.

local Box = require("termlib.widgets.box")
local Label = require("termlib.widgets.label")
local Button = require("termlib.widgets.button")

local Dialog = Box.extend(Box)
Dialog.__name = "Dialog"

function Dialog:init(opts)
  opts = opts or {}
  self.dialog_width = opts.width
  self.dialog_height = opts.height
  self.on_close = opts.on_close
  self.closable = opts.closable ~= false
  Box.init(self, {
    border = opts.border or "rounded",
    title = opts.title,
    title_align = opts.title_align or "left",
    padding = opts.padding or 1,
    gap = opts.gap or 1,
    border_style = opts.border_style,
    title_style = opts.title_style,
    style = opts.style,
  })
  -- opaque by default: dialogs sit above other content
  if opts.background == nil then self.background = "" else self.background = opts.background end
  if opts.message then
    self:add(Label.new{ text = opts.message, wrap = true, flex = 1 })
  end
  if opts.content then self:add(opts.content) end
  if opts.buttons and #opts.buttons > 0 then
    local row = Box.new{ direction = "row", gap = 2, height = 1, align = "center" }
    for _, spec in ipairs(opts.buttons) do
      if type(spec) == "string" then spec = { text = spec } end
      local button = Button.new{ text = spec.text or "OK" }
      button.on_click = function(btn)
        if spec.on_click then spec.on_click(btn, self) end
        if spec.close ~= false then self:close() end
      end
      row:add(button)
    end
    self:add(row)
  end
end

-- Center inside the layer rect instead of filling it.
function Dialog:layout(rect)
  local pw, ph = self:preferred_size(rect.w, rect.h)
  local w = math.min(rect.w, self.dialog_width or math.max(pw, math.min(40, rect.w)))
  local h = math.min(rect.h, self.dialog_height or math.max(ph, 3))
  local x = rect.x + math.floor((rect.w - w) / 2)
  local y = rect.y + math.floor((rect.h - h) / 2)
  Box.layout(self, { x = x, y = y, w = w, h = h })
end

function Dialog:on_key(event)
  if event.key == "escape" and self.closable then
    self:close()
    return true
  end
  return false
end

function Dialog:open(app)
  app = app or self.app
  if not app then error("termlib.dialog: open(app) needs an application", 2) end
  self._app = app
  app:push_layer(self)
  return self
end

function Dialog:close()
  if self.app then self.app:pop_layer(self) end
  if self.on_close then self.on_close(self) end
end

return Dialog
