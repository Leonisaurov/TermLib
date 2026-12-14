-- TermLib: DataGrid - a virtualized, source-backed data table.
--
--   tui.datagrid{
--     columns = {
--       { title = "id", width = 6, align = "right" },
--       { title = "name", flex = 1 },
--     },
--     source = {
--       count = function() return 1000000 end,
--       cell = function(row, col, column) return data(row, col) end,
--       style = function(row, col) return nil end,        -- optional
--     },
--     row_numbers = true,
--     on_select = function(row) ... end,
--     on_sort = function(column, direction) ... end,
--   }
--
-- Only the visible cells are ever requested from the source: the grid never
-- materializes the dataset. Columns wider than the terminal scroll by column
-- (left/right); each cell is truncated to its column. Rows are 1-based.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local DataGrid = Widget.extend()
DataGrid.__name = "DataGrid"

local function sanitize(text)
  text = tostring(text)
  text = text:gsub("\r\n", "␤"):gsub("[\r\n]", "␤"):gsub("\t", "→")
  return (text:gsub("[%z\1-\8\11\12\14-\31\127]", "·"))
end

function DataGrid:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.columns = opts.columns or {}
  self.source = opts.source or { count = function() return 0 end, cell = function() return "" end }
  self.header = opts.header ~= false
  self.row_numbers = opts.row_numbers or false
  self.selected = opts.selected or 1
  self.selected_col = opts.selected_col or 1
  self.offset = 1
  self.first_col = 1
  self.on_select = opts.on_select
  self.on_change = opts.on_change
  self.on_sort = opts.on_sort
  self.sort_column = opts.sort_column
  self.sort_direction = opts.sort_direction
  self.empty_text = opts.empty_text or "no rows"
  self.single_line = opts.single_line ~= false
  self.marker = opts.marker or "▸"
  self.focusable = true
end

function DataGrid:set_source(source, opts)
  self.source = source or { count = function() return 0 end, cell = function() return "" end }
  if not (opts and opts.keep_position) then
    self.selected = 1
    self.offset = 1
  end
  self:invalidate()
end

function DataGrid:count()
  local ok, n = pcall(self.source.count, self.source)
  return ok and tonumber(n) or 0
end

function DataGrid:header_height()
  return self.header and 2 or 0
end

function DataGrid:visible_rows()
  return math.max(0, self.h - self:header_height())
end

function DataGrid:row_number_width()
  if not self.row_numbers then return 0 end
  return math.max(3, #tostring(self:count())) + 1
end

function DataGrid:_col_spec(col)
  return type(col) == "table" and col or { title = tostring(col) }
end

function DataGrid:_col_title(col)
  return self:_col_spec(col).title or ""
end

function DataGrid:_col_align(col)
  return self:_col_spec(col).align or "left"
end

-- Widths for the columns starting at first_col that fit in the viewport.
function DataGrid:_widths()
  local gutter = self:row_number_width()
  local avail = math.max(0, self.w - gutter)
  local specs, fixed, flex_total = {}, 0, 0
  for i = self.first_col, #self.columns do
    local spec = self:_col_spec(self.columns[i])
    specs[#specs + 1] = spec
    if spec.width then
      fixed = fixed + spec.width
    else
      flex_total = flex_total + (spec.flex or 1)
    end
  end
  local gaps = math.max(0, #specs - 1)
  local each = flex_total > 0 and math.floor(math.max(0, avail - fixed - gaps) / flex_total) or 0
  local widths = {}
  local used = 0
  for i, spec in ipairs(specs) do
    local w = spec.width or each * (spec.flex or 1)
    w = math.max(1, w)
    if spec.min_width then w = math.max(w, spec.min_width) end
    if spec.max_width then w = math.min(w, spec.max_width) end
    if #widths > 0 and used + w > avail then break end -- the rest needs horizontal scroll
    widths[#widths + 1] = w
    used = used + w + 1
  end
  return widths, gutter
end

function DataGrid:_cell_text(row, col_index)
  local value = self.source.cell(row, col_index, self.columns[col_index])
  if value == nil then return "" end
  if self.single_line then return sanitize(value) end
  return tostring(value)
end

function DataGrid:_cell_style(row, col_index)
  if self.source.style then
    local ok, st = pcall(self.source.style, row, col_index, self.columns[col_index])
    if ok then return st end
  end
  return nil
end

function DataGrid:select(index, notify)
  local n = self:count()
  if n == 0 then return end
  self.selected = math.max(1, math.min(n, index))
  if notify and self.on_change then self.on_change(self.selected) end
  self:invalidate()
end

function DataGrid:toggle_sort(column)
  if not self.on_sort then return end
  local direction = "asc"
  if self.sort_column == column and self.sort_direction == "asc" then direction = "desc" end
  self.sort_column, self.sort_direction = column, direction
  self.on_sort(column, direction)
  self:invalidate()
end

function DataGrid:on_key(event)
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
  elseif event.key == "left" then
    self.selected_col = math.max(1, self.selected_col - 1)
    if self.selected_col < self.first_col then self.first_col = self.selected_col end
  elseif event.key == "right" then
    self.selected_col = math.min(#self.columns, self.selected_col + 1)
    local widths = self:_widths()
    local last = self.first_col + #widths - 1
    if self.selected_col > last then self.first_col = self.selected_col - #widths + 1 end
  elseif event.key == "enter" then
    if self.on_select then self.on_select(self.selected, self.selected_col) end
    return true
  else
    return false
  end
  self:invalidate()
  return true
end

function DataGrid:on_mouse(event)
  local n = self:count()
  if event.button == "wheel_up" then
    self:select(self.selected - 1, true)
    return true
  elseif event.button == "wheel_down" then
    self:select(self.selected + 1, true)
    return true
  elseif event.button == "left" and event.action == "press" then
    if event.y < self.y + self:header_height() then
      -- header click: sort the column under the cursor
      local widths, gutter = self:_widths()
      local x = self.x + gutter
      for i, w in ipairs(widths) do
        if event.x >= x and event.x < x + w then
          self:toggle_sort(self.first_col + i - 1)
          return true
        end
        x = x + w + 1
      end
      return true
    end
    local idx = self.offset + (event.y - self.y - self:header_height())
    if idx >= 1 and idx <= n then
      self:select(idx)
      if self.on_select then self.on_select(idx, self.selected_col) end
    end
    return true
  end
  return false
end

function DataGrid:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local n = self:count()
  local widths, gutter = self:_widths()
  local y = self.y

  if self.header then
    local x = self.x
    if gutter > 0 then
      screen:print(x, y, unicode.fit("#", gutter - 1, "right") .. " ", self:style_of("table_header"))
      x = x + gutter
    end
    for i, w in ipairs(widths) do
      local index = self.first_col + i - 1
      local title = self:_col_title(self.columns[index])
      if self.sort_column == index then
        title = title .. (self.sort_direction == "desc" and " ▼" or " ▲")
      end
      screen:print(x, y, unicode.fit(title, w, self:_col_align(self.columns[index])),
        self:style_of(self.sort_column == index and "title_accent" or "table_header"))
      x = x + w + 1
    end
    y = y + 1
    screen:hline(self.x, y, self.w, "─", self:style_of("border"))
    y = y + 1
  end

  if n == 0 then
    screen:print(self.x, y, unicode.truncate(self.empty_text, self.w), self:style_of("muted"))
    return
  end

  local visible = self:visible_rows()
  if self.selected < self.offset then self.offset = self.selected end
  if self.selected >= self.offset + visible then self.offset = self.selected - visible + 1 end
  self.offset = math.max(1, math.min(self.offset, math.max(1, n - visible + 1)))

  for i = 0, visible - 1 do
    local row = self.offset + i
    if row > n then break end
    local is_sel = row == self.selected
    local base = is_sel and (self.focused and "table_selected_focused" or "table_selected")
      or "table_row"
    local x = self.x
    local line_y = y + i
    if gutter > 0 then
      local number = tostring(row)
      if is_sel then number = self.marker .. number:sub(#self.marker + 1) end
      screen:print(x, line_y, unicode.fit(number, gutter - 1, "right") .. " ", self:style_of(base))
      x = x + gutter
    end
    for c, w in ipairs(widths) do
      local col_index = self.first_col + c - 1
      local text = self:_cell_text(row, col_index)
      local role = base
      if is_sel and self.focused and col_index == self.selected_col then role = "table_cell_focused" end
      local cell_style = self:_cell_style(row, col_index)
      screen:print(x, line_y,
        unicode.fit(text, w, self:_col_align(self.columns[col_index])),
        cell_style or self:style_of(role))
      x = x + w + 1
    end
  end
end

return DataGrid
