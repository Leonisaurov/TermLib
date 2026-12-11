-- TermLib: Tooltip - a small non-modal, non-focusable popup.
--   tui.tooltip.show(app, "Saved", x, y, { timeout = 1500 })
--   tui.tooltip.hide(app)

local Popup = require("termlib.widgets.popup")
local Box = require("termlib.widgets.box")
local Label = require("termlib.widgets.label")
local unicode = require("termlib.unicode")

local M = {}

function M.show(app, text, x, y, opts)
  opts = opts or {}
  M.hide(app)
  local box = Box.new{
    border = opts.border or "rounded",
    padding = { l = 1, r = 1, t = 0, b = 0 },
    background = opts.background,
  }
  box:add(Label.new{ text = text })
  local w = math.min(opts.max_width or 50, unicode.strwidth(text) + 4)
  local popup = Popup.new{ x = x, y = y, w = w, h = 3, child = box }
  app:push_layer(popup, { modal = false, focus = false })
  app._tooltip_layer = popup
  if opts.timeout ~= false then
    app:after(opts.timeout or 1500, function() M.hide(app) end)
  end
  return popup
end

function M.hide(app)
  if app._tooltip_layer then
    app:pop_layer(app._tooltip_layer)
    app._tooltip_layer = nil
  end
end

return M
