-- TermLib: DiffView - unified line diff with hunk navigation.
--
--   local diff = tui.diffview{ old = before, new = after }
--   diff:set_texts(before, after)
--   diff:next_hunk() / diff:prev_hunk() / diff:stats()
--
-- Lines are compared with an LCS over the changed middle (bounded: very large
-- pairs fall back to a replace block instead of quadratic memory). Added lines
-- are marked "+", removed "-", hunks "@@"; the markers and styles are
-- independent of color.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")

local DiffView = Widget.extend()
DiffView.__name = "DiffView"

local CONTEXT = 3
local MAX_DP_CELLS = 2000000

local function split_lines(text)
  local lines = {}
  text = tostring(text or ""):gsub("\r\n", "\n")
  for line in (text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  -- a trailing newline does not create a last empty line
  if #lines > 1 and lines[#lines] == "" and text:sub(-1) == "\n" then
    lines[#lines] = nil
  end
  return lines
end
DiffView.split_lines = split_lines

--- Line operations between two line arrays: array of { tag, text, a, b }
-- where tag is " ", "-", "+" and a/b are the 1-based source line numbers.
local function line_ops(a, b)
  local n, m = #a, #b
  local prefix = 0
  while prefix < n and prefix < m and a[prefix + 1] == b[prefix + 1] do prefix = prefix + 1 end
  local suffix = 0
  while suffix < n - prefix and suffix < m - prefix
    and a[n - suffix] == b[m - suffix] do suffix = suffix + 1 end

  local ops = {}
  for i = 1, prefix do ops[#ops + 1] = { tag = " ", text = a[i], a = i, b = i } end

  local mid_a, mid_b = {}, {}
  for i = prefix + 1, n - suffix do mid_a[#mid_a + 1] = a[i] end
  for i = prefix + 1, m - suffix do mid_b[#mid_b + 1] = b[i] end
  local na, nb = #mid_a, #mid_b

  if na * nb <= MAX_DP_CELLS then
    -- LCS lengths suffix-style: lcs[i][j] for mid_a[i..], mid_b[j..]
    local lcs = {}
    for i = na + 1, 1, -1 do
      local row = {}
      lcs[i] = row
      for j = nb + 1, 1, -1 do
        if i == na + 1 or j == nb + 1 then
          row[j] = 0
        elseif mid_a[i] == mid_b[j] then
          row[j] = lcs[i + 1][j + 1] + 1
        else
          row[j] = math.max(lcs[i + 1][j], lcs[i][j + 1])
        end
      end
    end
    local i, j = 1, 1
    while i <= na or j <= nb do
      if i <= na and j <= nb and mid_a[i] == mid_b[j] then
        ops[#ops + 1] = { tag = " ", text = mid_a[i], a = prefix + i, b = prefix + j }
        i, j = i + 1, j + 1
      elseif j > nb or (i <= na and lcs[i + 1][j] >= lcs[i][j + 1]) then
        ops[#ops + 1] = { tag = "-", text = mid_a[i], a = prefix + i }
        i = i + 1
      else
        ops[#ops + 1] = { tag = "+", text = mid_b[j], b = prefix + j }
        j = j + 1
      end
    end
  else
    for i = 1, na do ops[#ops + 1] = { tag = "-", text = mid_a[i], a = prefix + i } end
    for j = 1, nb do ops[#ops + 1] = { tag = "+", text = mid_b[j], b = prefix + j } end
  end

  for i = 1, suffix do
    ops[#ops + 1] = { tag = " ", text = a[n - suffix + i], a = n - suffix + i, b = m - suffix + i }
  end
  return ops
end
DiffView.line_ops = line_ops

function DiffView:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.offset = 1
  self.hunk = 0
  self.hunks = {}
  self.focusable = true
  self.empty_text = opts.empty_text or "no differences"
  if opts.old or opts.new then self:set_texts(opts.old or "", opts.new or "") end
end

--- Recompute the diff and the hunk list.
function DiffView:set_texts(old, new)
  self.ops = line_ops(split_lines(old), split_lines(new))
  self.hunks = {}
  for index, op in ipairs(self.ops) do
    if op.tag ~= " " then
      local last = self.hunks[#self.hunks]
      if not last or index > last.last + CONTEXT * 2 + 1 then
        self.hunks[#self.hunks + 1] = { first = index, last = index }
      else
        last.last = index
      end
    end
  end
  self.hunk = 0
  self.offset = 1
  self:invalidate()
  return self
end

function DiffView:stats()
  local adds, dels = 0, 0
  for _, op in ipairs(self.ops or {}) do
    if op.tag == "+" then adds = adds + 1 elseif op.tag == "-" then dels = dels + 1 end
  end
  return { added = adds, removed = dels, hunks = #self.hunks }
end

function DiffView:_go_hunk(direction)
  if #self.hunks == 0 then return false end
  local index = self.hunk + direction
  if index < 1 then index = #self.hunks end
  if index > #self.hunks then index = 1 end
  self.hunk = index
  local hunk = self.hunks[index]
  self.offset = math.max(1, hunk.first - CONTEXT)
  self:invalidate()
  return true
end

function DiffView:next_hunk() return self:_go_hunk(1) end
function DiffView:prev_hunk() return self:_go_hunk(-1) end

function DiffView:on_key(event)
  if event.key == "n" or event.key == "]" then
    return self:next_hunk()
  elseif event.key == "p" or event.key == "[" then
    return self:prev_hunk()
  elseif event.key == "down" then
    self.offset = math.min(#self.ops, self.offset + 1)
  elseif event.key == "up" then
    self.offset = math.max(1, self.offset - 1)
  elseif event.key == "pagedown" then
    self.offset = math.min(#self.ops, self.offset + math.max(1, self.h - 1))
  elseif event.key == "pageup" then
    self.offset = math.max(1, self.offset - math.max(1, self.h - 1))
  elseif event.key == "home" then
    self.offset = 1
  elseif event.key == "end" then
    self.offset = math.max(1, #self.ops - self.h + 1)
  else
    return false
  end
  self:invalidate()
  return true
end

function DiffView:on_mouse(event)
  if event.button == "wheel_up" then
    self.offset = math.max(1, self.offset - 1)
    return true
  elseif event.button == "wheel_down" then
    self.offset = math.min(#self.ops, self.offset + 1)
    return true
  end
  return false
end

function DiffView:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  if not self.ops or #self.ops == 0 then
    screen:print(self.x, self.y, unicode.truncate(self.empty_text, self.w), self:style_of("muted"))
    return
  end
  for i = 0, self.h - 1 do
    local op = self.ops[self.offset + i]
    if not op then break end
    local line = op.tag .. " " .. op.text
    local role = op.tag == "+" and "diff_add" or op.tag == "-" and "diff_del" or "diff_context"
    screen:print(self.x, self.y + i, unicode.fit(line, self.w), self:style_of(role))
  end
end

return DiffView
