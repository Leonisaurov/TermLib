-- TermLib: off-screen cell buffer and diff renderer.
-- A Screen holds cells in a grid. print/fill/box write into it, render(prev)
-- returns only the escape sequences needed to turn prev into self.

local ansi = require("termlib.ansi")
local utf8 = require("termlib.utf8")
local wcwidth = require("termlib.wcwidth")
local unicode = require("termlib.unicode")
local stylib = require("termlib.style")

local M = {}

local Screen = {}
Screen.__index = Screen
M.Screen = Screen

local BORDERS = {
  single = { tl = "┌", tr = "┐", bl = "└", br = "┘", h = "─", v = "│" },
  rounded = { tl = "╭", tr = "╮", bl = "╰", br = "╯", h = "─", v = "│" },
  double = { tl = "╔", tr = "╗", bl = "╚", br = "╝", h = "═", v = "║" },
  heavy = { tl = "┏", tr = "┓", bl = "┗", br = "┛", h = "━", v = "┃" },
  ascii = { tl = "+", tr = "+", bl = "+", br = "+", h = "-", v = "|" },
}
M.borders = BORDERS

local function blank()
  return { ch = " ", s = "" }
end

local function clear_cell(cell)
  cell.ch, cell.s, cell.w, cell.cont = " ", "", nil, nil
end

local function put_cell(cell, ch, sgr, w, cont)
  cell.ch, cell.s, cell.w, cell.cont = ch, sgr, w, cont
end

function Screen.new(w, h)
  local self = setmetatable({
    w = 0, h = 0,
    cursor = { x = 1, y = 1, visible = false },
    width_policy = unicode.policy,
  }, Screen)
  self:resize(w or 80, h or 24)
  return self
end

--- Configure how ambiguous-width and emoji clusters are measured.
function Screen:set_width_policy(policy)
  self.width_policy = policy or unicode.policy
end

function Screen:resize(w, h)
  w = math.max(1, math.floor(w))
  h = math.max(1, math.floor(h))
  local cells = {}
  for y = 1, h do
    local row = {}
    for x = 1, w do row[x] = blank() end
    cells[y] = row
  end
  self.cells, self.w, self.h = cells, w, h
  if self.cursor.x > w then self.cursor.x = w end
  if self.cursor.y > h then self.cursor.y = h end
end

--- Intersect a clip rectangle with the current clip region.
function Screen:push_clip(x, y, w, h)
  local cur = self._clip or { x = 1, y = 1, w = self.w, h = self.h }
  local nx = math.max(cur.x, x)
  local ny = math.max(cur.y, y)
  local right = math.min(cur.x + cur.w - 1, x + w - 1)
  local bottom = math.min(cur.y + cur.h - 1, y + h - 1)
  self._clip_stack = self._clip_stack or {}
  self._clip_stack[#self._clip_stack + 1] = self._clip
  self._clip = {
    x = nx, y = ny,
    w = math.max(0, right - nx + 1),
    h = math.max(0, bottom - ny + 1),
  }
end

function Screen:pop_clip()
  local stack = self._clip_stack
  if stack and #stack > 0 then
    self._clip = table.remove(stack)
  else
    self._clip = nil
  end
end

--- True when the cell is outside the current clip region.
function Screen:clipped(x, y)
  local c = self._clip
  if not c then return false end
  return x < c.x or x >= c.x + c.w or y < c.y or y >= c.y + c.h
end

function Screen:clip_rect()
  return self._clip
end

function Screen:clear(st)
  local sgr = stylib.sgr(st)
  for y = 1, self.h do
    local row = self.cells[y]
    for x = 1, self.w do
      local c = row[x]
      c.ch, c.s, c.w, c.cont = " ", sgr, nil, nil
    end
  end
end

-- Erase whatever character covers cell (x, y), including the other half of a
-- wide character, so invariants (lead + continuation) always hold.
function Screen:_clear_covering(x, y)
  local row = self.cells[y]
  if not row or not row[x] then return end
  local c = row[x]
  if c.cont then
    if x > 1 and row[x - 1] then clear_cell(row[x - 1]) end
    clear_cell(c)
  elseif c.w == 2 then
    clear_cell(c)
    if row[x + 1] then clear_cell(row[x + 1]) end
  end
end

--- Write a single cell. ch is one UTF-8 character, w its display width.
-- Cells are mutated in place: a full repaint must not allocate one table per
-- terminal cell, which was the dominant GC cost of headless frames.
function Screen:set(x, y, ch, st, w)
  if x < 1 or x > self.w or y < 1 or y > self.h then return end
  if self:clipped(x, y) then return end
  w = w or 1
  local sgr = stylib.sgr(st)
  local row = self.cells[y]
  self:_clear_covering(x, y)
  local cell = row[x]
  if w == 2 then
    if x + 1 > self.w then
      put_cell(cell, " ", sgr, nil, nil)
      return
    end
    self:_clear_covering(x + 1, y)
    put_cell(cell, ch, sgr, 2, nil)
    put_cell(row[x + 1], "", sgr, nil, true)
  else
    put_cell(cell, ch, sgr, nil, nil)
  end
end

--- Get the cell at (x, y).
function Screen:get(x, y)
  local row = self.cells[y]
  return row and row[x]
end

-- Place one cluster in the non-ASCII print path with the SGR resolved once.
-- Mirrors Screen:set's wide-cell invariants and clip handling.
local function place_cluster(cells, width, height, clip, sgr, px, py, ch, w)
  if px < 1 or px > width or py < 1 or py > height then return end
  if clip and (px < clip.x or px >= clip.x + clip.w
    or py < clip.y or py >= clip.y + clip.h) then return end
  local row = cells[py]
  local function clear_at(xx)
    local c = row[xx]
    if not c then return end
    if c.cont then
      if xx > 1 then clear_cell(row[xx - 1]) end
      clear_cell(c)
    elseif c.w == 2 then
      clear_cell(c)
      clear_cell(row[xx + 1])
    end
  end
  clear_at(px)
  if w == 2 then
    if px + 1 > width then
      clear_cell(row[px])
      row[px].ch, row[px].s = " ", sgr
      return
    end
    clear_at(px + 1)
    put_cell(row[px], ch, sgr, 2, nil)
    put_cell(row[px + 1], "", sgr, nil, true)
  else
    put_cell(row[px], ch, sgr, nil, nil)
  end
end

--- Print text at (x, y). Handles grapheme clusters, wide chars and "\n".
-- Returns the x position after the last character.
function Screen:print(x, y, text, st)
  if text == nil then return x end
  local text_s = tostring(text)
  -- Fast path for printable ASCII (labels, numbers, code, 90% of UI text):
  -- no grapheme iterator, cluster strings or width lookups per cell; the
  -- SGR sequence is resolved once instead of once per character.
  if not text_s:find("[%z\1-\31\127-\255]") then
    local sgr = stylib.sgr(st)
    local cx, cy = x, y
    local clip = self._clip
    local width, height = self.w, self.h
    local cells = self.cells
    for i = 1, #text_s do
      if cx > width then break end
      if cy >= 1 and cy <= height and cx >= 1 then
        local visible = true
        if clip then
          visible = cx >= clip.x and cx < clip.x + clip.w
            and cy >= clip.y and cy < clip.y + clip.h
        end
        if visible then
          local row = cells[cy]
          local cell = row[cx]
          if cell.cont then
            if cx > 1 and row[cx - 1] then clear_cell(row[cx - 1]) end
            clear_cell(cell)
          elseif cell.w == 2 then
            clear_cell(cell)
            if row[cx + 1] then clear_cell(row[cx + 1]) end
          end
          cell.ch, cell.s, cell.w, cell.cont = text_s:sub(i, i), sgr, nil, nil
        end
      end
      cx = cx + 1
    end
    return cx
  end
  local cx, cy = x, y
  local start_x = x
  local last_lead = nil
  local sgr = stylib.sgr(st)
  local width, height = self.w, self.h
  local cells = self.cells
  local clip = self._clip
  for cluster in unicode.clusters(text_s) do
    local first = cluster:byte(1)
    if #cluster == 1 and first and first < 32 then
      if first == 10 then
        cy = cy + 1
        cx = start_x
        last_lead = nil
      elseif first == 9 then
        local n = 4 - ((cx - start_x) % 4)
        cx = cx + n
        last_lead = nil
      end
    else
      local w = unicode.width(cluster, self.width_policy)
      if w == 0 then
        if last_lead then
          local cell = cells[cy] and cells[cy][last_lead]
          if cell then cell.ch = cell.ch .. cluster end
        end
      else
        place_cluster(cells, width, height, clip, sgr, cx, cy, cluster, w)
        last_lead = cx
        cx = cx + w
      end
    end
    if cx > width then break end
  end
  return cx
end

-- Fast cell write for single-width glyphs with the SGR already resolved.
-- Mirrors Screen:set's wide-cell cleanup and clip handling so fill/hline/vline
-- avoid one style parse and one method call per cell (borders, backgrounds).
local function write_plain(self, x, y, ch, sgr)
  local row = self.cells[y]
  local cell = row[x]
  if cell.cont then
    if x > 1 and row[x - 1] then
      local prev = row[x - 1]
      prev.ch, prev.s, prev.w, prev.cont = " ", "", nil, nil
    end
    cell.ch, cell.s, cell.w, cell.cont = " ", "", nil, nil
  elseif cell.w == 2 then
    cell.ch, cell.s, cell.w, cell.cont = " ", "", nil, nil
    if row[x + 1] then
      local next_cell = row[x + 1]
      next_cell.ch, next_cell.s, next_cell.w, next_cell.cont = " ", "", nil, nil
    end
  end
  cell.ch, cell.s, cell.w, cell.cont = ch, sgr, nil, nil
end

function Screen:fill(x, y, w, h, ch, st)
  ch = ch or " "
  local x1, y1 = math.max(1, x), math.max(1, y)
  local x2, y2 = math.min(self.w, x + w - 1), math.min(self.h, y + h - 1)
  local clip = self._clip
  if clip then
    x1 = math.max(x1, clip.x)
    y1 = math.max(y1, clip.y)
    x2 = math.min(x2, clip.x + clip.w - 1)
    y2 = math.min(y2, clip.y + clip.h - 1)
  end
  if x1 > x2 or y1 > y2 then return end
  local sgr = stylib.sgr(st)
  for yy = y1, y2 do
    local row = self.cells[yy]
    for xx = x1, x2 do
      local cell = row[xx]
      if cell.cont or cell.w == 2 then
        write_plain(self, xx, yy, ch, sgr)
      else
        cell.ch, cell.s, cell.w, cell.cont = ch, sgr, nil, nil
      end
    end
  end
end

function Screen:hline(x, y, w, ch, st)
  if y < 1 or y > self.h then return end
  local x1 = math.max(1, x)
  local x2 = math.min(self.w, x + w - 1)
  local clip = self._clip
  if clip then
    if y < clip.y or y >= clip.y + clip.h then return end
    x1 = math.max(x1, clip.x)
    x2 = math.min(x2, clip.x + clip.w - 1)
  end
  if x1 > x2 then return end
  local sgr = stylib.sgr(st)
  local row = self.cells[y]
  for xx = x1, x2 do
    local cell = row[xx]
    if cell.cont or cell.w == 2 then
      write_plain(self, xx, y, ch, sgr)
    else
      cell.ch, cell.s, cell.w, cell.cont = ch, sgr, nil, nil
    end
  end
end

function Screen:vline(x, y, h, ch, st)
  if x < 1 or x > self.w then return end
  local y1 = math.max(1, y)
  local y2 = math.min(self.h, y + h - 1)
  local clip = self._clip
  if clip then
    if x < clip.x or x >= clip.x + clip.w then return end
    y1 = math.max(y1, clip.y)
    y2 = math.min(y2, clip.y + clip.h - 1)
  end
  if y1 > y2 then return end
  local sgr = stylib.sgr(st)
  for yy = y1, y2 do
    local row = self.cells[yy]
    local cell = row[x]
    if cell.cont or cell.w == 2 then
      write_plain(self, x, yy, ch, sgr)
    else
      cell.ch, cell.s, cell.w, cell.cont = ch, sgr, nil, nil
    end
  end
end

--- Draw a border box, optionally with a title on the top edge.
function Screen:box(x, y, w, h, opts)
  opts = opts or {}
  local chars = BORDERS[opts.border or "single"]
  if not chars or w < 2 or h < 2 then return end
  local st = opts.style
  self:set(x, y, chars.tl, st)
  self:set(x + w - 1, y, chars.tr, st)
  self:set(x, y + h - 1, chars.bl, st)
  self:set(x + w - 1, y + h - 1, chars.br, st)
  self:hline(x + 1, y, w - 2, chars.h, st)
  self:hline(x + 1, y + h - 1, w - 2, chars.h, st)
  self:vline(x, y + 1, h - 2, chars.v, st)
  self:vline(x + w - 1, y + 1, h - 2, chars.v, st)
  if opts.title and opts.title ~= "" and w > 4 then
    local title = unicode.truncate(opts.title, w - 4)
    local len = unicode.strwidth(title) + 2
    local tx = x + 1
    if opts.title_align == "center" then
      tx = x + math.floor((w - len) / 2)
    elseif opts.title_align == "right" then
      tx = x + w - len - 1
    end
    self:print(tx, y, " " .. title .. " ", opts.title_style or st)
  end
end

--- Plain text snapshot, one line per row (trailing spaces trimmed by default).
function Screen:to_string(opts)
  opts = opts or {}
  local lines = {}
  for y = 1, self.h do
    local parts = {}
    for x = 1, self.w do
      local c = self.cells[y][x]
      if not c.cont then parts[#parts + 1] = c.ch end
    end
    local line = table.concat(parts)
    if opts.trim ~= false then line = line:gsub("%s+$", "") end
    lines[y] = line
  end
  return table.concat(lines, "\n")
end

--- Set the terminal cursor position requested after the next render.
function Screen:set_cursor(x, y, visible)
  self.cursor.x = math.max(1, math.min(self.w, math.floor(x)))
  self.cursor.y = math.max(1, math.min(self.h, math.floor(y)))
  self.cursor.visible = visible ~= false
end

--- Escape sequence that transforms prev into self (full paint when prev is nil).
-- When regions is given, only those rectangles are scanned for differences.
function Screen:render(prev, regions)
  if prev and (prev.w ~= self.w or prev.h ~= self.h) then prev = nil end
  local cells = self.cells
  local prev_cells = prev and prev.cells
  local width, height = self.w, self.h
  local sgr_seq = ansi.sgr

  local out = {}
  local function emit(s) out[#out + 1] = s end

  -- Full paint without regions: every row is one cursor move and one linear
  -- scan; no diff bookkeeping or per-cell closure calls.
  if not prev and not (regions and #regions > 0) then
    emit(ansi.home() .. ansi.clear())
    local cur_s = nil
    for y = 1, height do
      emit(ansi.move(1, y))
      local row = cells[y]
      local x = 1
      while x <= width do
        local c = row[x]
        if c.cont then
          x = x + 1
        else
          if c.s ~= cur_s then
            emit(sgr_seq(c.s))
            cur_s = c.s
          end
          emit(c.ch)
          x = x + (c.w or 1)
        end
      end
    end
    emit(ansi.reset())
    if self.cursor.visible then
      emit(ansi.move(self.cursor.x, self.cursor.y) .. ansi.show_cursor())
    else
      emit(ansi.hide_cursor())
    end
    return table.concat(out)
  end

  if not prev then emit(ansi.home() .. ansi.clear()) end

  local cur_s = nil
  local cx, cy = nil, nil

  local function move(x, y)
    if cx ~= x or cy ~= y then
      emit(ansi.move(x, y))
      cx, cy = x, y
    end
  end

  local function put(cell)
    if cell.s ~= cur_s then
      emit(sgr_seq(cell.s))
      cur_s = cell.s
    end
    emit(cell.ch)
    cx = cx + (cell.w or 1)
  end

  local function scan(y, x1, x2)
    x1 = math.max(1, x1)
    x2 = math.min(width, x2)
    local row = cells[y]
    local prow = prev_cells and prev_cells[y]
    while x1 > 1 and row[x1] and row[x1].cont do x1 = x1 - 1 end
    if x2 < width and row[x2] and row[x2].w == 2 then x2 = x2 + 1 end
    local x = x1
    while x <= x2 do
      local is_changed
      local c = row[x]
      if prow then
        if c.cont then
          is_changed = false
        else
          local p = prow[x]
          is_changed = c.ch ~= p.ch or c.s ~= p.s
        end
      else
        is_changed = not c.cont
      end
      if is_changed then
        local sx = x
        while sx > 1 and row[sx].cont do sx = sx - 1 end
        local ex = x
        while ex <= x2 do
          local ce = row[ex]
          if prow then
            if ce.cont or ce.ch == prow[ex].ch and ce.s == prow[ex].s then break end
          end
          if ce.w == 2 then ex = ex + 1 end
          if prow and prow[ex] and prow[ex].w == 2 then ex = ex + 1 end
          ex = ex + 1
        end
        local rx = sx
        while rx <= ex - 1 do
          local rc = row[rx]
          if rc.cont then
            rx = rx + 1
          else
            move(rx, y)
            put(rc)
            rx = rx + (rc.w or 1)
          end
        end
        x = ex
      else
        x = x + 1
      end
    end
  end

  if regions and #regions > 0 then
    for _, region in ipairs(regions) do
      local y1 = math.max(1, region.y)
      local y2 = math.min(height, region.y + region.h - 1)
      for y = y1, y2 do
        scan(y, region.x, region.x + region.w - 1)
      end
    end
  else
    for y = 1, height do
      scan(y, 1, width)
    end
  end

  emit(ansi.reset())
  if self.cursor.visible then
    emit(ansi.move(self.cursor.x, self.cursor.y) .. ansi.show_cursor())
  else
    emit(ansi.hide_cursor())
  end
  return table.concat(out)
end
--- Copy a rectangle of cells from another screen (deep copy of cells).
function Screen:copy_region_from(other, x, y, w, h)
  for yy = math.max(1, y), math.min(self.h, y + h - 1) do
    for xx = math.max(1, x), math.min(self.w, x + w - 1) do
      local c = other.cells[yy][xx]
      put_cell(self.cells[yy][xx], c.ch, c.s, c.w, c.cont)
    end
  end
end

M.new = Screen.new

return M
