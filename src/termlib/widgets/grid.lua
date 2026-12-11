-- TermLib: Grid layout container.
-- columns = 3, or { 10, "1fr", "50%", "auto" }
-- rows   = optional table of the same specs (defaults to "1fr" rows)
-- Children are placed in reading order, or with child.grid_row/grid_col.

local Widget = require("termlib.widget")
local size = require("termlib.size")

local Grid = Widget.extend()
Grid.__name = "Grid"

function Grid:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.columns = opts.columns or 1
  self.rows = opts.rows
  self.gap = opts.gap or 0
  self.column_gap = opts.column_gap or opts.gap or 0
  self.row_gap = opts.row_gap or opts.gap or 0
end

function Grid:_column_specs()
  if type(self.columns) == "number" then
    local specs = {}
    for i = 1, self.columns do specs[i] = "1fr" end
    return specs
  end
  return self.columns
end

function Grid:_row_count()
  if type(self.rows) == "table" then return #self.rows end
  local cols = math.max(1, #self:_column_specs())
  local count = math.max(1, math.ceil(#self.children / cols))
  for _, child in ipairs(self.children) do
    if child.grid_row and child.grid_row > count then count = child.grid_row end
  end
  return count
end

function Grid:_row_specs()
  if type(self.rows) == "table" then return self.rows end
  local specs = {}
  for i = 1, self:_row_count() do specs[i] = "1fr" end
  return specs
end

function Grid:_place(child, index, cols)
  local col = child.grid_col or ((index - 1) % cols + 1)
  local row = child.grid_row or math.floor((index - 1) / cols + 1)
  return row, col
end

local function resolve_tracks(specs, available, gap, preferred_of)
  local n = #specs
  local total_gap = gap * math.max(0, n - 1)
  local space = math.max(0, available - total_gap)
  local sizes, fixed_total, fr_total = {}, 0, 0
  for i, spec in ipairs(specs) do
    if spec == "auto" then
      sizes[i] = preferred_of(i) or 0
      fixed_total = fixed_total + sizes[i]
    elseif spec == "1fr" or spec == "fr" then
      fr_total = fr_total + 1
    elseif type(spec) == "table" and spec.fr then
      fr_total = fr_total + spec.fr
    else
      sizes[i] = size.resolve(spec, space, 0)
      fixed_total = fixed_total + sizes[i]
    end
  end
  local rest = math.max(0, space - fixed_total)
  for i, spec in ipairs(specs) do
    if sizes[i] == nil then
      local fr = 1
      if type(spec) == "table" and spec.fr then fr = spec.fr end
      sizes[i] = fr_total > 0 and math.floor(rest * fr / fr_total) or 0
    end
  end
  return sizes
end

function Grid:layout_children()
  local cols = self:_column_specs()
  local rows = self:_row_specs()
  local ncols = math.max(1, #cols)

  local children = {}
  local col_pref, row_pref = {}, {}
  for _, child in ipairs(self.children) do
    if child.visible then
      children[#children + 1] = child
      local index = #children
      local row, col = self:_place(child, index, ncols)
      local pw, ph = child:preferred_size(self.w, self.h)
      col_pref[col] = math.max(col_pref[col] or 0, pw)
      row_pref[row] = math.max(row_pref[row] or 0, ph)
    end
  end

  local col_sizes = resolve_tracks(cols, self.w, self.column_gap,
    function(i) return col_pref[i] end)
  local row_sizes = resolve_tracks(rows, self.h, self.row_gap,
    function(i) return row_pref[i] end)

  local xs, ys = {}, {}
  local x = self.x
  for i = 1, #cols do
    xs[i] = x
    x = x + col_sizes[i] + self.column_gap
  end
  local y = self.y
  for i = 1, #rows do
    ys[i] = y
    y = y + row_sizes[i] + self.row_gap
  end

  for index, child in ipairs(children) do
    local row, col = self:_place(child, index, ncols)
    if xs[col] and ys[row] then
      child:layout{ x = xs[col], y = ys[row], w = col_sizes[col], h = row_sizes[row] }
    end
  end
end

function Grid:preferred_size(max_w, max_h)
  local cols = self:_column_specs()
  local rows = self:_row_specs()
  local ncols = math.max(1, #cols)
  local col_pref, row_pref = {}, {}
  for index, child in ipairs(self.children) do
    if child.visible then
      local row, col = self:_place(child, index, ncols)
      local pw, ph = child:preferred_size(max_w or math.huge, max_h or math.huge)
      col_pref[col] = math.max(col_pref[col] or 0, pw)
      row_pref[row] = math.max(row_pref[row] or 0, ph)
    end
  end
  local w, h = 0, 0
  for i = 1, #cols do w = w + (col_pref[i] or 1) + (i > 1 and self.column_gap or 0) end
  for i = 1, #rows do h = h + (row_pref[i] or 1) + (i > 1 and self.row_gap or 0) end
  return math.min(w, max_w or math.huge), math.min(h, max_h or math.huge)
end

return Grid
