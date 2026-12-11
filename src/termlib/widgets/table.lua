-- TermLib: scrollable data table.
-- columns: { { title = "Name", width = 12, align = "left", key = "name" }, ... }
-- rows: array of arrays, or array of tables (column.key is used when present).

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local Table = Widget.extend()
Table.__name = "Table"

function Table:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.columns = opts.columns or {}
  self.rows = opts.rows or {}
  self.header = opts.header ~= false
  self.selected = opts.selected or 1
  self.offset = 1
  self.on_select = opts.on_select
  self.on_change = opts.on_change
  self.accessor = opts.accessor
  self.focusable = true
end

function Table:set_rows(rows)
  self.rows = rows or {}
  self.selected = math.max(1, math.min(self.selected, #self.rows))
  self:invalidate()
end

function Table:_col_title(col)
  if type(col) == "table" then return col.title or col[1] or "" end
  return tostring(col)
end

function Table:_col_width_spec(col)
  if type(col) == "table" then return col.width end
  return nil
end

function Table:_col_align(col)
  if type(col) == "table" then return col.align end
  return "left"
end

function Table:_cell(row, col, ci)
  if self.accessor then
    local v = self.accessor(row, col, ci)
    if v ~= nil then return tostring(v) end
  end
  if type(row) == "table" then
    if type(col) == "table" and col.key and row[col.key] ~= nil then
      return tostring(row[col.key])
    end
    if row[ci] ~= nil then return tostring(row[ci]) end
  end
  return ""
end

function Table:_widths()
  local n = #self.columns
  local widths = {}
  local fixed, flexible = 0, 0
  for i, col in ipairs(self.columns) do
    local w = self:_col_width_spec(col)
    if w then
      widths[i] = w
      fixed = fixed + w
    else
      flexible = flexible + 1
    end
  end
  local avail = math.max(0, self.w - (n - 1))
  local each = flexible > 0 and math.floor(math.max(0, avail - fixed) / flexible) or 0
  for i = 1, n do
    if not widths[i] then widths[i] = each end
  end
  return widths
end

function Table:_header_height()
  return self.header and 2 or 0
end

function Table:preferred_size(max_w, max_h)
  local w = 0
  local widths = {}
  for i, col in ipairs(self.columns) do
    widths[i] = self:_col_width_spec(col) or unicode.strwidth(self:_col_title(col))
    w = w + widths[i] + (i > 1 and 1 or 0)
  end
  local h = #self.rows + self:_header_height()
  return math.min(w, max_w or math.huge), math.min(math.max(1, h), max_h or math.huge)
end

function Table:on_key(event)
  local n = #self.rows
  if n == 0 then return false end
  local page = math.max(1, self.h - self:_header_height())
  if event.key == "up" then
    self.selected = math.max(1, self.selected - 1)
  elseif event.key == "down" then
    self.selected = math.min(n, self.selected + 1)
  elseif event.key == "pageup" then
    self.selected = math.max(1, self.selected - page)
  elseif event.key == "pagedown" then
    self.selected = math.min(n, self.selected + page)
  elseif event.key == "home" then
    self.selected = 1
  elseif event.key == "end" then
    self.selected = n
  elseif event.key == "enter" then
    if self.on_select then self.on_select(self.rows[self.selected], self.selected) end
    return true
  else
    return false
  end
  if self.on_change then self.on_change(self.rows[self.selected], self.selected) end
  self:invalidate()
  return true
end

function Table:on_mouse(event)
  if event.button == "wheel_up" then
    self.selected = math.max(1, self.selected - 1)
    self:invalidate()
    return true
  elseif event.button == "wheel_down" then
    self.selected = math.min(#self.rows, self.selected + 1)
    self:invalidate()
    return true
  elseif event.button == "left" and event.action == "press" then
    local idx = self.offset + (event.y - self.y - self:_header_height())
    if idx >= 1 and idx <= #self.rows then
      self.selected = idx
      self:invalidate()
      if self.on_select then self.on_select(self.rows[idx], idx) end
    end
    return true
  end
  return false
end

function Table:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local widths = self:_widths()
  local y = self.y

  if self.header then
    local parts = {}
    for i, col in ipairs(self.columns) do
      parts[#parts + 1] = unicode.fit(self:_col_title(col), widths[i], self:_col_align(col))
    end
    screen:print(self.x, y, unicode.truncate(table.concat(parts, " "), self.w), self:style_of("table_header"))
    y = y + 1
    screen:hline(self.x, y, self.w, "─", self:style_of("border"))
    y = y + 1
  end

  local visible = self.h - self:_header_height()
  local n = #self.rows
  if n == 0 then return end
  if self.selected < self.offset then self.offset = self.selected end
  if self.selected >= self.offset + visible then self.offset = self.selected - visible + 1 end
  self.offset = math.max(1, math.min(self.offset, math.max(1, n - visible + 1)))

  for i = 0, visible - 1 do
    local idx = self.offset + i
    local row = self.rows[idx]
    if not row then break end
    local is_sel = idx == self.selected
    local role = is_sel and (self.focused and "table_selected_focused" or "table_selected") or "table_row"
    local st = self:style_of(role)
    local parts = {}
    for ci, col in ipairs(self.columns) do
      parts[#parts + 1] = unicode.fit(self:_cell(row, col, ci), widths[ci], self:_col_align(col))
    end
    screen:print(self.x, y + i, unicode.truncate(table.concat(parts, " "), self.w), st)
  end
end

return Table
