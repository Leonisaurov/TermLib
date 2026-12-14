-- TermLib: Form - a vertical form with labels, validation and submit.
--
--   local form = tui.form{
--     label_width = 12,
--     fields = {
--       { name = "name", label = "Name", widget = tui.input{},
--         required = true, validate = function(v) if #v < 3 then return "too short" end end },
--       { name = "level", label = "Level", widget = tui.select{ options = { "a", "b" } } },
--       { name = "binary", label = "Binary", widget = tui.checkbox{ label = "" } },
--     },
--     on_submit = function(values) ... end,
--     on_cancel = function() ... end,
--   }
--   form:validate()      -- false, { name = "too short" }
--   form:values()        -- { name = "...", level = "a", binary = false }
--
-- Errors are drawn under their field with a "✗" marker (not color alone).

local Widget = require("termlib.widget")
local Box = require("termlib.widgets.box")
local Label = require("termlib.widgets.label")
local unicode = require("termlib.unicode")

local Form = Widget.extend()
Form.__name = "Form"

function Form:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.fields = {}
  self.errors = {}
  self.label_width = opts.label_width or 12
  self.gap = opts.gap or 0
  self.on_submit = opts.on_submit
  self.on_cancel = opts.on_cancel
  self.focusable = false
  for _, spec in ipairs(opts.fields or {}) do self:add_field(spec) end
end

--- Read a value from any field widget: get_value/value/checked conventions.
function Form.value_of(widget)
  if type(widget.get_value) == "function" then return widget:get_value() end
  if type(widget.value) == "function" then return widget:value() end
  if widget.value ~= nil then return widget.value end
  if widget.checked ~= nil then return widget.checked end
  return nil
end

--- Add one field. spec: name, label, widget, required, validate(value, form),
-- hint. Returns the field widget.
function Form:add_field(spec)
  local widget = spec.widget
  local row = Box.new{ direction = "row", height = 1, gap = 1 }
  local label = Label.new{
    text = (spec.label or spec.name or "") .. ":",
    width = self.label_width,
    style = "form_label",
  }
  row:add(label)
  widget.label_width = nil
  widget.flex = 1
  row:add(widget)
  local error_label = Label.new{ text = "", style = "form_error" }
  error_label.visible = false
  self:add(row)
  self:add(error_label)
  self.fields[#self.fields + 1] = {
    name = spec.name, spec = spec, widget = widget,
    row = row, error_label = error_label,
  }
  return widget
end

function Form:field(name)
  for _, field in ipairs(self.fields) do
    if field.name == name then return field end
  end
end

function Form:widget(name)
  local field = self:field(name)
  return field and field.widget
end

--- Current values by field name.
function Form:values()
  local values = {}
  for _, field in ipairs(self.fields) do
    values[field.name] = Form.value_of(field.widget)
  end
  return values
end

--- Set an error for one field (shown under it) and return it.
function Form:set_error(name, message)
  local field = self:field(name)
  if not field then return end
  if message then
    self.errors[name] = message
    field.error_label:set_text("✗ " .. message)
    field.error_label.visible = true
  else
    self.errors[name] = nil
    field.error_label:set_text("")
    field.error_label.visible = false
  end
  self:invalidate()
  return message
end

function Form:clear_errors()
  for _, field in ipairs(self.fields) do
    self:set_error(field.name, nil)
  end
end

--- Validate every field: required first, then the field's validate function.
-- Returns true, or false and the errors table.
function Form:validate()
  self:clear_errors()
  local ok = true
  for _, field in ipairs(self.fields) do
    local value = Form.value_of(field.widget)
    local message
    if field.spec.required then
      if value == nil or value == "" or value == false then
        message = field.spec.required_message or "required"
      end
    end
    if not message and field.spec.validate then
      message = field.spec.validate(value, self)
    end
    if message then
      ok = false
      self:set_error(field.name, message)
    end
  end
  if not ok then
    -- focus the first invalid widget so keyboard users land on the error
    for _, field in ipairs(self.fields) do
      if self.errors[field.name] then
        if self.app then self.app:focus_widget(field.widget) end
        break
      end
    end
  end
  return ok, self.errors
end

--- Validate and run on_submit(values) when valid.
function Form:submit()
  local ok, errors = self:validate()
  if ok then
    if self.on_submit then self.on_submit(self:values(), self) end
    return true
  end
  return false, errors
end

function Form:on_key(event)
  if event.key == "enter" and event.ctrl then
    self:submit()
    return true
  elseif event.key == "escape" and self.on_cancel then
    self.on_cancel(self)
    return true
  end
  return false
end

function Form:preferred_size(max_w, max_h)
  local w, h = 0, 0
  for _, field in ipairs(self.fields) do
    local rw, rh = field.row:preferred_size(max_w, 1)
    w = math.max(w, rw)
    h = h + rh + (field.error_label.visible and 1 or 0)
  end
  return math.min(w, max_w or math.huge), math.min(h, max_h or math.huge)
end

-- Children are laid out by Form itself: each field row followed by its error.
function Form:layout_children()
  local y = self.y
  for _, field in ipairs(self.fields) do
    if y > self.y + self.h - 1 then break end
    field.row:layout{ x = self.x, y = y, w = self.w, h = 1 }
    y = y + 1
    if field.error_label.visible then
      field.error_label:layout{ x = self.x + self.label_width + 1, y = y, w = math.max(0, self.w - self.label_width - 1), h = 1 }
      y = y + 1
    else
      field.error_label:layout{ x = self.x, y = y, w = 0, h = 0 }
    end
  end
end

function Form:draw(screen)
  screen:push_clip(self.x, self.y, self.w, self.h)
  for _, field in ipairs(self.fields) do
    if field.row:in_clip(screen) then field.row:draw(screen) end
    if field.error_label.visible and field.error_label:in_clip(screen) then
      field.error_label:draw(screen)
    end
  end
  screen:pop_clip()
end

return Form
