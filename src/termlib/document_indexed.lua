-- TermLib: indexed hybrid document (piece table + line index).
--
-- A persistent implicit treap over pieces of the original text and an
-- append-only list of "added" segments. Every node carries subtree
-- aggregates (byte size and newline count), so locating a byte offset, a
-- line start or the line of an offset is O(log n) on average, while edits
-- are O(log n) and undo/redo is a root swap (old roots share their nodes: no
-- document copies). Pieces are capped at CHUNK bytes and each piece builds
-- its newline index lazily, so a line lookup never scans a whole buffer.
--
-- Interface (same as the other backends, byte offsets are 0-based):
--   doc:text() / len() / line_count() / line(i) / insert(offset, s) /
--   delete(offset, n) / find(needle, init) / memory()
-- Extra:
--   line_offset(i)      0-based byte offset of line i's first byte
--   line_of_offset(o)   1-based line containing byte offset o
--   line_col(o)         1-based line, 1-based column
--   offset(line, col)   0-based byte offset from a 1-based line/column
--   replace(offset, n, s)
--   begin_group() / end_group()   coalesce edits into one undo step
--   undo() / redo() / can_undo() / can_redo()
--   checkpoint() / restore(root)  O(1) root swap for external undo stacks
--   set_undo_limit(n)   cap (or disable with 0) the internal undo history
--   version()           increments on every applied edit

local M = {}

-- Pieces are capped to this many bytes so line lookups scan a bounded
-- window instead of an arbitrarily large piece.
local CHUNK = 4096

local Node = {}
Node.__index = Node

local function count_newlines(s)
  local _, count = s:gsub("\n", "\n")
  return count
end

local function piece_size(piece)
  return piece.stop - piece.start + 1
end

local function node_size(node)
  return node and node.size or 0
end

local function node_lines(node)
  return node and node.lines or 0
end

local function make_node(piece, left, right, priority)
  return setmetatable({
    piece = piece,
    left = left,
    right = right,
    priority = priority,
    size = node_size(left) + piece_size(piece) + node_size(right),
    lines = node_lines(left) + piece.newlines + node_lines(right),
  }, Node)
end

local Document = {}
Document.__index = Document
M.Document = Document

--- Create an indexed document from an initial string.
function M.new(text)
  text = text or ""
  local doc = setmetatable({
    original = text,
    added = {}, -- append-only list of strings, one per inserted chunk
    _priority = 0,
    _undo = {},
    _redo = {},
    _group_depth = 0,
    _version = 0,
  }, Document)
  local root
  for start = 1, #text, CHUNK do
    local piece = doc:_new_piece("original", start, math.min(#text, start + CHUNK - 1))
    root = doc:_merge(root, make_node(piece, nil, nil, doc:_next_priority()))
  end
  doc.root = root
  return doc
end

function Document:_next_priority()
  -- Deterministic LCG: reproducible runs, pseudo-random balancing.
  self._priority = (self._priority * 1103515245 + 12345) % 2147483648
  return self._priority
end

--- Buffer string a piece points into. Added chunks are kept in segments so
-- an edit never copies the whole inserted history.
function Document:_piece_buffer(piece)
  if piece.buffer == "original" then return self.original end
  return self.added[piece.segment]
end

function Document:_merge(left, right)
  if not left then return right end
  if not right then return left end
  if left.priority > right.priority then
    return make_node(left.piece, left.left, self:_merge(left.right, right), left.priority)
  end
  return make_node(right.piece, self:_merge(left, right.left), right.right, right.priority)
end

function Document:_new_piece(buffer, start, stop, segment)
  local piece = { buffer = buffer, segment = segment, start = start, stop = stop }
  local text = self:_piece_buffer(piece):sub(start, stop)
  piece.newlines = count_newlines(text)
  return piece
end

--- Lazily indexed newline positions of a piece (absolute in its buffer).
-- Pieces are immutable ranges, so the index is built once and shared by
-- every tree that references the piece.
function Document:_piece_newlines(piece)
  if piece.nl then return piece.nl end
  local text = self:_piece_buffer(piece)
  local list = {}
  local position = piece.start - 1
  while true do
    local found = text:find("\n", position + 1, true)
    if not found or found > piece.stop then break end
    list[#list + 1] = found
    position = found
  end
  piece.nl = list
  return list
end

--- Split a tree into the first `offset` bytes and the rest.
function Document:_split(root, offset)
  if not root then return nil, nil end
  local left_size = node_size(root.left)
  local size = piece_size(root.piece)
  if offset <= left_size then
    local left, right = self:_split(root.left, offset)
    return left, make_node(root.piece, right, root.right, root.priority)
  elseif offset >= left_size + size then
    local left, right = self:_split(root.right, offset - left_size - size)
    return make_node(root.piece, root.left, left, root.priority), right
  end
  local inside = offset - left_size
  local piece = root.piece
  local left_piece = self:_new_piece(piece.buffer, piece.start, piece.start + inside - 1, piece.segment)
  local right_piece = {
    buffer = piece.buffer,
    segment = piece.segment,
    start = piece.start + inside,
    stop = piece.stop,
    newlines = piece.newlines - left_piece.newlines,
  }
  return self:_merge(root.left, make_node(left_piece, nil, nil, self:_next_priority())),
    self:_merge(make_node(right_piece, nil, nil, self:_next_priority()), root.right)
end

function Document:_snapshot()
  if self._group_depth > 0 then return end
  if self._undo_limit and self._undo_limit <= 0 then return end
  self._undo[#self._undo + 1] = self.root
  if self._undo_limit then
    while #self._undo > self._undo_limit do table.remove(self._undo, 1) end
  end
  self._redo = {}
end

--- Cap the internal undo history (0 disables it) and trim the oldest entries.
-- Useful for owners such as the Editor that keep their own checkpoints.
function Document:set_undo_limit(n)
  self._undo_limit = n
  while n and #self._undo > n do table.remove(self._undo, 1) end
end

--- Opaque checkpoint of the current tree, for an external undo stack.
-- Nodes are shared, so an old checkpoint stays valid and costs no copy.
function Document:checkpoint()
  return self.root
end

--- Restore a tree returned by checkpoint().
function Document:restore(root)
  self.root = root
  self._version = self._version + 1
end

function Document:begin_group()
  if self._group_depth == 0 then self._group_root = self.root end
  self._group_depth = self._group_depth + 1
end

function Document:end_group()
  if self._group_depth == 0 then return end
  self._group_depth = self._group_depth - 1
  if self._group_depth == 0 then
    if self._group_root ~= self.root and not (self._undo_limit and self._undo_limit <= 0) then
      self._undo[#self._undo + 1] = self._group_root
      if self._undo_limit then
        while #self._undo > self._undo_limit do table.remove(self._undo, 1) end
      end
      self._redo = {}
    end
    self._group_root = nil
  end
end

function Document:can_undo() return #self._undo > 0 end
function Document:can_redo() return #self._redo > 0 end

function Document:undo()
  if #self._undo == 0 then return false end
  local root = table.remove(self._undo)
  self._redo[#self._redo + 1] = self.root
  self.root = root
  self._version = self._version + 1
  return true
end

function Document:redo()
  if #self._redo == 0 then return false end
  local root = table.remove(self._redo)
  self._undo[#self._undo + 1] = self.root
  self.root = root
  self._version = self._version + 1
  return true
end

function Document:version() return self._version end

function Document:len()
  return node_size(self.root)
end

function Document:line_count()
  return node_lines(self.root) + 1
end

function Document:memory()
  local nodes = 0
  local function visit(node)
    if not node then return end
    nodes = nodes + 1
    visit(node.left)
    visit(node.right)
  end
  visit(self.root)
  local added = 0
  for _, segment in ipairs(self.added) do added = added + #segment end
  return #self.original + added + nodes * 48
end

--- Text of the byte range [start, stop) (0-based start).
function Document:slice(start, stop)
  return self:_range(start, stop)
end

--- Collect the text of a byte range [start, stop) (0-based start).
function Document:_range(start, stop)
  local out = {}
  local function visit(node, from, to)
    if not node or from >= to then return end
    local left_size = node_size(node.left)
    local size = piece_size(node.piece)
    if from < left_size then
      visit(node.left, from, math.min(to, left_size))
    end
    local piece_from = math.max(from, left_size)
    local piece_to = math.min(to, left_size + size)
    if piece_from < piece_to then
      local buffer = self:_piece_buffer(node.piece)
      out[#out + 1] = buffer:sub(
        node.piece.start + (piece_from - left_size),
        node.piece.start + (piece_to - left_size) - 1)
    end
    if to > left_size + size then
      visit(node.right, math.max(from, left_size + size) - (left_size + size), to - (left_size + size))
    end
  end
  visit(self.root, start, stop)
  return table.concat(out)
end

function Document:text()
  local out = {}
  local function visit(node)
    if not node then return end
    visit(node.left)
    out[#out + 1] = self:_piece_buffer(node.piece):sub(node.piece.start, node.piece.stop)
    visit(node.right)
  end
  visit(self.root)
  return table.concat(out)
end

--- First plain-text match whose start is at or after `init` (0-based byte
-- offset), or nil. Walks the pieces in order and only carries the bytes
-- needed to match across piece boundaries: the document is never
-- materialized, so the cost does not allocate a copy of the whole text.
function Document:find_plain(query, init)
  if not query or query == "" then return nil end
  init = math.max(0, init or 0)
  local overlap = #query - 1
  local pos = 0   -- bytes before the current piece
  local carry = "" -- tail of the text before the current piece
  local found
  local function visit(node)
    if not node or found then return end
    visit(node.left)
    if found then return end
    local piece = node.piece
    local data = self:_piece_buffer(piece):sub(piece.start, piece.stop)
    local hay = carry .. data
    local base = pos - #carry -- 0-based offset of hay's first byte
    local from = math.max(1, init - base + 1)
    local at = hay:find(query, from, true)
    if at then
      found = base + at - 1
      return
    end
    pos = pos + #data
    if overlap > 0 then
      carry = hay:sub(math.max(1, #hay - overlap + 1))
    else
      carry = ""
    end
    visit(node.right)
  end
  visit(self.root)
  return found
end

function Document:insert(offset, s)
  if s == nil or s == "" then return end
  if offset < 0 or offset > self:len() then
    error("document: insert offset out of range: " .. tostring(offset), 2)
  end
  self:_snapshot()
  local left, right = self:_split(self.root, offset)
  local subtree
  for start = 1, #s, CHUNK do
    local chunk = s:sub(start, math.min(#s, start + CHUNK - 1))
    self.added[#self.added + 1] = chunk
    local piece = self:_new_piece("added", 1, #chunk, #self.added)
    subtree = self:_merge(subtree, make_node(piece, nil, nil, self:_next_priority()))
  end
  self.root = self:_merge(self:_merge(left, subtree), right)
  self._version = self._version + 1
end

function Document:delete(offset, n)
  if n <= 0 then return end
  local len = self:len()
  if offset < 0 or offset >= len then
    error("document: delete offset out of range: " .. tostring(offset), 2)
  end
  n = math.min(n, len - offset)
  self:_snapshot()
  local left, rest = self:_split(self.root, offset)
  local _, right = self:_split(rest, n)
  self.root = self:_merge(left, right)
  self._version = self._version + 1
end

function Document:replace(offset, n, s)
  self:begin_group()
  self:delete(offset, n)
  self:insert(offset, s)
  self:end_group()
end

--- 0-based offset of the k-th newline (1-based k), or nil.
function Document:_newline_offset(k)
  if k <= 0 then return nil end
  local node = self.root
  local base = 0
  while node do
    local left_lines = node_lines(node.left)
    local piece = node.piece
    if k <= left_lines then
      node = node.left
    elseif k <= left_lines + piece.newlines then
      local position = self:_piece_newlines(piece)[k - left_lines]
      if not position then return nil end
      return base + node_size(node.left) + position - piece.start
    else
      k = k - left_lines - piece.newlines
      base = base + node_size(node.left) + piece_size(piece)
      node = node.right
    end
  end
  return nil
end

--- 0-based offset of the first byte of line i (1-based).
function Document:line_offset(i)
  if i <= 1 then return 0 end
  local newline = self:_newline_offset(i - 1)
  if not newline then return nil end
  return newline + 1
end

function Document:line(i)
  local start = self:line_offset(i)
  if not start then return nil end
  local stop = self:_newline_offset(i)
  if not stop then stop = self:len() end
  return self:_range(start, stop)
end

--- Number of newlines in the first `offset` bytes.
function Document:_lines_before(offset)
  local node = self.root
  local count = 0
  local base = 0
  while node do
    local left_size = node_size(node.left)
    local size = piece_size(node.piece)
    if offset <= base + left_size then
      node = node.left
    elseif offset >= base + left_size + size then
      count = count + node_lines(node.left) + node.piece.newlines
      base = base + left_size + size
      node = node.right
    else
      count = count + node_lines(node.left)
      local inside = offset - base - left_size
      if inside > 0 then
        -- Binary search the piece's lazy newline index: bounded by the
        -- piece size, never by the whole document.
        local list = self:_piece_newlines(node.piece)
        local limit = node.piece.start + inside - 1
        local lo, hi = 1, #list
        while lo <= hi do
          local mid = math.floor((lo + hi) / 2)
          if list[mid] <= limit then lo = mid + 1 else hi = mid - 1 end
        end
        count = count + hi
      end
      return count
    end
  end
  return count
end

function Document:line_of_offset(offset)
  offset = math.max(0, math.min(offset, self:len()))
  return self:_lines_before(offset) + 1
end

function Document:line_col(offset)
  local line = self:line_of_offset(offset)
  local start = self:line_offset(line) or 0
  return line, offset - start + 1
end

function Document:offset(line, col)
  local start = self:line_offset(line)
  if not start then return nil end
  local max_len = #(self:line(line) or "")
  col = math.max(1, math.min(col or 1, max_len + 1))
  return start + col - 1
end

function Document:find(needle, init)
  return self:text():find(needle, init or 1, true)
end

return M
