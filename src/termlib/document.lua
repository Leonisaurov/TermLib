-- TermLib: document storage backends for large text.
--
-- Common interface (byte offsets: the number of bytes before the position,
-- i.e. 0-based; `find` returns 1-based positions like string.find):
--   doc:text()            whole document as a string
--   doc:len()             byte length
--   doc:line_count()
--   doc:line(i)           1-based line (O(line) for byte-oriented backends)
--   doc:insert(offset, s)
--   doc:delete(offset, n)
--   doc:find(needle, init) plain-text search -> position or nil
--   doc:memory()          approximate stored bytes (documented estimate)
--
-- Three implementations are provided so the editor can choose based on
-- measurements (see benchmarks/document_bench.lua):
--   document.lines(text)       array of lines (line-centric, O(n) offset map)
--   document.gapbuffer(text)   gap buffer (great locality, O(n) worst case)
--   document.piecetable(text)  piece table (cheap bulk edits, piece scan)

local M = {}

-- Indexed hybrid backend (piece table + line index); see termlib/document_indexed.lua.
M.indexed = function(text)
  return require("termlib.document_indexed").new(text)
end

local function split_lines(text)
  local lines = {}
  for line in ((text or "") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
  if #lines == 0 then lines = { "" } end
  return lines
end

-- ---------------------------------------------------------------------------
-- lines
-- ---------------------------------------------------------------------------

local Lines = {}
Lines.__index = Lines

function M.lines(text)
  return setmetatable({ lines = split_lines(text or ""), _start_cache = nil }, Lines)
end

function Lines:text()
  return table.concat(self.lines, "\n")
end

function Lines:len()
  local total = #self.lines - 1
  for _, line in ipairs(self.lines) do total = total + #line end
  return total
end

function Lines:line_count() return #self.lines end
function Lines:line(i) return self.lines[i] end

function Lines:_starts()
  if self._start_cache then return self._start_cache end
  local starts, pos = {}, 1
  for i, line in ipairs(self.lines) do
    starts[i] = pos
    pos = pos + #line + 1
  end
  starts[#self.lines + 1] = pos
  self._start_cache = starts
  return starts
end

function Lines:_locate(offset)
  local starts = self:_starts()
  local position = offset + 1
  local lo, hi = 1, #self.lines
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if starts[mid] <= position then lo = mid else hi = mid - 1 end
  end
  return lo, position - starts[lo] + 1
end

function Lines:insert(offset, s)
  local index, col = self:_locate(offset)
  local line = self.lines[index]
  local joined = line:sub(1, col - 1) .. s .. line:sub(col)
  local parts = split_lines(joined)
  self.lines[index] = parts[1]
  for i = 2, #parts do
    table.insert(self.lines, index + i - 1, parts[i])
  end
  self._start_cache = nil
end

function Lines:delete(offset, n)
  if n <= 0 then return end
  local index, col = self:_locate(offset)
  local line = self.lines[index]
  local head = line:sub(1, col - 1)
  local tail = line:sub(col)
  local removed_from_tail = math.min(n, #tail)
  tail = tail:sub(removed_from_tail + 1)
  local remaining = n - removed_from_tail
  while remaining > 0 and index < #self.lines do
    local next_line = self.lines[index + 1]
    remaining = remaining - 1 -- the newline
    local eat = math.min(remaining, #next_line)
    tail = tail .. next_line:sub(eat + 1)
    remaining = remaining - eat
    table.remove(self.lines, index + 1)
  end
  self.lines[index] = head .. tail
  self._start_cache = nil
end

function Lines:find(needle, init)
  init = init or 1
  local text = self:text()
  local start = text:find(needle, init, true)
  return start
end

function Lines:memory()
  local total = 0
  for _, line in ipairs(self.lines) do total = total + #line + 16 end
  return total
end

-- ---------------------------------------------------------------------------
-- gap buffer
-- ---------------------------------------------------------------------------

local Gap = {}
Gap.__index = Gap

function M.gapbuffer(text)
  text = text or ""
  return setmetatable({ before = text, after = "" }, Gap)
end

function Gap:text()
  return self.before .. self.after
end

function Gap:len()
  return #self.before + #self.after
end

function Gap:_move(offset)
  local pos = #self.before
  if offset < pos then
    self.after = self.before:sub(offset + 1) .. self.after
    self.before = self.before:sub(1, offset)
  elseif offset > pos then
    local shift = offset - pos
    self.before = self.before .. self.after:sub(1, shift)
    self.after = self.after:sub(shift + 1)
  end
end

function Gap:insert(offset, s)
  self:_move(offset)
  self.before = self.before .. s
end

function Gap:delete(offset, n)
  if n <= 0 then return end
  self:_move(offset)
  self.after = self.after:sub(n + 1)
end

function Gap:line_count()
  local text = self:text()
  local count = 1
  for _ in text:gmatch("\n") do count = count + 1 end
  return count
end

function Gap:line(i)
  local text = self:text()
  local current = 1
  local pos = 1
  while current < i do
    local next_pos = text:find("\n", pos, true)
    if not next_pos then return nil end
    pos = next_pos + 1
    current = current + 1
  end
  local stop = text:find("\n", pos, true)
  return text:sub(pos, stop and stop - 1 or #text)
end

function Gap:find(needle, init)
  return self:text():find(needle, init or 1, true)
end

function Gap:memory()
  return #self.before + #self.after
end

-- ---------------------------------------------------------------------------
-- piece table
-- ---------------------------------------------------------------------------

local PieceTable = {}
PieceTable.__index = PieceTable

function M.piecetable(text)
  text = text or ""
  local pieces = {}
  if #text > 0 then pieces[1] = { buffer = "original", start = 1, stop = #text } end
  return setmetatable({ original = text, added = "", pieces = pieces }, PieceTable)
end

function PieceTable:_buffer(name)
  if name == "original" then return self.original end
  return self.added
end

function PieceTable:text()
  local out = {}
  for _, piece in ipairs(self.pieces) do
    local buf = self:_buffer(piece.buffer)
    if piece.stop >= piece.start then
      out[#out + 1] = buf:sub(piece.start, piece.stop)
    end
  end
  return table.concat(out)
end

function PieceTable:len()
  local total = 0
  for _, piece in ipairs(self.pieces) do
    total = total + math.max(0, piece.stop - piece.start + 1)
  end
  return total
end

-- Split the piece containing 0-based position `inside`; returns piece index.
function PieceTable:_split(index, inside)
  local piece = self.pieces[index]
  if not piece then return index end
  local size = piece.stop - piece.start + 1
  if inside <= 0 or inside >= size then return index end
  local right = { buffer = piece.buffer, start = piece.start + inside, stop = piece.stop }
  piece.stop = piece.start + inside - 1
  table.insert(self.pieces, index + 1, right)
  return index + 1
end

-- Locate a 0-based offset: returns piece index, offset inside the piece.
function PieceTable:_locate(offset)
  local pos = 0
  for i, piece in ipairs(self.pieces) do
    local size = math.max(0, piece.stop - piece.start + 1)
    if offset < pos + size or (offset == pos + size and i == #self.pieces) then
      return i, offset - pos
    end
    pos = pos + size
  end
  return #self.pieces, self.pieces[#self.pieces]
    and math.max(0, self.pieces[#self.pieces].stop - self.pieces[#self.pieces].start + 1) or 0
end

function PieceTable:insert(offset, s)
  if s == "" then return end
  local added_start = #self.added + 1
  self.added = self.added .. s
  local index, inside = self:_locate(offset)
  if #self.pieces == 0 then
    self.pieces[1] = { buffer = "added", start = added_start, stop = #self.added }
    return
  end
  local piece = self.pieces[index]
  local size = piece.stop - piece.start + 1
  if inside == 0 then
    table.insert(self.pieces, index, { buffer = "added", start = added_start, stop = #self.added })
  elseif inside >= size then
    table.insert(self.pieces, index + 1, { buffer = "added", start = added_start, stop = #self.added })
  else
    local right = { buffer = piece.buffer, start = piece.start + inside, stop = piece.stop }
    piece.stop = piece.start + inside - 1
    table.insert(self.pieces, index + 1, { buffer = "added", start = added_start, stop = #self.added })
    table.insert(self.pieces, index + 2, right)
  end
end

function PieceTable:delete(offset, n)
  if n <= 0 then return end
  local stop_offset = offset + n
  local index, inside = self:_locate(offset)
  -- cut the left piece
  local piece = self.pieces[index]
  if not piece then return end
  local size = piece.stop - piece.start + 1
  if inside > 0 then
    local right = { buffer = piece.buffer, start = piece.start + inside, stop = piece.stop }
    piece.stop = piece.start + inside - 1
    table.insert(self.pieces, index + 1, right)
    index = index + 1
  end
  -- remove pieces until the end offset
  local pos = offset
  while index <= #self.pieces and pos < stop_offset do
    piece = self.pieces[index]
    size = math.max(0, piece.stop - piece.start + 1)
    if pos + size <= stop_offset then
      table.remove(self.pieces, index)
      pos = pos + size
    else
      piece.start = piece.start + (stop_offset - pos)
      pos = stop_offset
    end
  end
end

function PieceTable:line_count()
  local count = 1
  for _ in self:text():gmatch("\n") do count = count + 1 end
  return count
end

function PieceTable:line(i)
  local text = self:text()
  local current, pos = 1, 1
  while current < i do
    local next_pos = text:find("\n", pos, true)
    if not next_pos then return nil end
    pos = next_pos + 1
    current = current + 1
  end
  local stop = text:find("\n", pos, true)
  return text:sub(pos, stop and stop - 1 or #text)
end

function PieceTable:find(needle, init)
  return self:text():find(needle, init or 1, true)
end

function PieceTable:memory()
  local total = #self.original + #self.added
  for _ in ipairs(self.pieces) do total = total + 32 end
  return total
end

M.Lines = Lines
M.GapBuffer = Gap
M.PieceTable = PieceTable

return M
