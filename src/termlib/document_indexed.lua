-- TermLib: indexed hybrid document (piece table + line index).
--
-- A persistent implicit treap over pieces of the original text and of
-- inserted segments. Every node carries subtree aggregates (byte size and
-- newline count), so locating a byte offset, a line start or the line of an
-- offset is O(log n) on average, while edits are O(log n) and undo/redo is a
-- root swap (old roots share their nodes: no document copies). Pieces are
-- capped at CHUNK bytes and each piece builds its newline index lazily, so a
-- line lookup never scans a whole buffer.
--
-- Memory: inserted text lives in segment tables referenced directly by the
-- pieces that use them (there is no append-only list pinning every segment
-- forever). Roots handed out by checkpoint() are registered weakly, so
-- compact_segments() only rewrites pieces reachable from roots that are
-- still alive: external snapshots keep their content and never dangle.
-- defrag() incrementally coalesces the current tree (a window at a time) so
-- sustained editing does not accumulate one node per split/merge; both
-- operations are bounded per call and can run from an idle handler.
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
--   stats()             counts of the current tree
--   measure()           estimated live/history bytes (documented estimate)
--   defrag(opts)        one bounded window of current-tree coalescing
--   compact_segments(opts)  reclaim dead bytes of the live segments

local M = {}

-- Pieces are capped to this many bytes so line lookups scan a bounded
-- window instead of an arbitrarily large piece.
local CHUNK = 4096

local Node = {}
Node.__index = Node

-- The empty tree is nil, and a Lua array cannot hold nil: undo/redo stacks
-- store this sentinel instead so an undo that reaches an empty document can
-- still be redone.
local EMPTY_ROOT = {}

local function stack_push(stack, root)
  stack[#stack + 1] = root or EMPTY_ROOT
end

local function stack_pop(stack)
  local value = table.remove(stack)
  if value == EMPTY_ROOT then return nil end
  return value
end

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
    _roots = setmetatable({}, { __mode = "k" }), -- live external checkpoints
    _priority = 0,
    _undo = {},
    _redo = {},
    _group_depth = 0,
    _version = 0,
  }, Document)
  local segment = { data = text }
  local root
  for start = 1, #text, CHUNK do
    local piece = doc:_new_piece(segment, start, math.min(#text, start + CHUNK - 1))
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

--- Buffer string a piece points into. Pieces reference segment tables
-- directly, so a segment dies with the last live piece that uses it.
function Document:_piece_buffer(piece)
  return piece.buffer.data
end

function Document:_merge(left, right)
  if not left then return right end
  if not right then return left end
  if left.priority > right.priority then
    return make_node(left.piece, left.left, self:_merge(left.right, right), left.priority)
  end
  return make_node(right.piece, self:_merge(left, right.left), right.right, right.priority)
end

function Document:_new_piece(buffer, start, stop)
  local piece = { buffer = buffer, start = start, stop = stop }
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
  local left_piece = self:_new_piece(piece.buffer, piece.start, piece.start + inside - 1)
  local right_piece = {
    buffer = piece.buffer,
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
  stack_push(self._undo, self.root)
  if self._undo_limit then
    while #self._undo > self._undo_limit do table.remove(self._undo, 1) end
  end
  self._redo = {}
end

--- Cap the internal undo history (0 disables it) and trim the oldest entries.
-- Disabling the history also drops any pending redo state: with no history
-- there is nothing that redo could validly restore.
function Document:set_undo_limit(n)
  self._undo_limit = n
  while n and #self._undo > n do table.remove(self._undo, 1) end
  if n and n <= 0 then
    self._undo = {}
    self._redo = {}
  end
end

--- Opaque checkpoint of the current tree, for an external undo stack.
-- Nodes are shared, so an old checkpoint stays valid and costs no copy. The
-- root is registered weakly: while the caller keeps it alive,
-- compact_segments() preserves everything it can reach.
function Document:checkpoint()
  local root = self.root
  if root then self._roots[root] = true end
  return root
end

--- Restore a tree returned by checkpoint().
function Document:restore(root)
  if root then self._roots[root] = true end
  self.root = root
  self._version = self._version + 1
end

--- Forget a checkpoint root the caller no longer holds. It is ignored when
-- the root is still the current tree, a group root or part of the document's
-- own undo/redo stacks; the caller is responsible for not releasing a root it
-- still keeps elsewhere (a released root is simply not preserved by the next
-- compaction, which never corrupts it: unmarked pieces keep their segment).
function Document:release(root)
  if not root or root == EMPTY_ROOT then return end
  if root == self.root or root == self._group_root then return end
  for _, entry in ipairs(self._undo) do if entry == root then return end end
  for _, entry in ipairs(self._redo) do if entry == root then return end end
  self._roots[root] = nil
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
      stack_push(self._undo, self._group_root)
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

--- Run fn(document) as one undo step. Every edit inside the call is grouped;
-- if fn raises, the document is restored to the state before the transaction,
-- the failed step is dropped from the history and the error is re-raised.
-- Nested transactions are savepoints: an inner failure rolls back only the
-- inner edits, and the outer transaction decides whether to continue.
-- Returns what fn returns.
function Document:transaction(fn)
  local snapshot = self:checkpoint()
  local redo_before = self._redo
  local undo_before = #self._undo
  self:begin_group()
  local ok, result = pcall(fn, self)
  self:end_group()
  if not ok then
    self:restore(snapshot)
    if #self._undo == undo_before + 1 then table.remove(self._undo) end
    self._redo = redo_before
    self:release(snapshot)
    error(result, 0)
  end
  self:release(snapshot)
  return result
end

function Document:undo()
  if #self._undo == 0 then return false end
  local root = stack_pop(self._undo)
  stack_push(self._redo, self.root)
  self.root = root
  self._version = self._version + 1
  return true
end

function Document:redo()
  if self._undo_limit and self._undo_limit <= 0 then return false end
  if #self._redo == 0 then return false end
  local root = stack_pop(self._redo)
  stack_push(self._undo, self.root)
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
  local segments = {}
  local function visit(node)
    if not node then return end
    nodes = nodes + 1
    segments[node.piece.buffer] = true
    visit(node.left)
    visit(node.right)
  end
  visit(self.root)
  local bytes = 0
  for segment in pairs(segments) do bytes = bytes + #segment.data end
  return bytes + nodes * 48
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
    local segment = { data = chunk }
    local piece = self:_new_piece(segment, 1, #chunk)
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

-- Memory accounting -------------------------------------------------------
--
-- Estimated bytes per retained object. A small Lua table with 5-6 fields
-- costs roughly 170-250 B on x86_64 (Lua 5.4/5.5), a newline list stores one
-- number per entry. These are conservative estimates used only to make
-- retention budgets comparable and to report history cost; they never
-- influence correctness.
local NODE_COST = 200
local PIECE_COST = 200
local NEWLINE_ENTRY_COST = 16
local SEGMENT_HEADER_COST = 32

local function estimate(found)
  return found.nodes * NODE_COST
    + found.pieces * PIECE_COST
    + found.newline_entries * NEWLINE_ENTRY_COST
    + found.segment_bytes
    + found.segments * SEGMENT_HEADER_COST
end

--- Every root that may still be in use: the current tree, external
-- checkpoints still alive (weak registry), and the internal undo/redo stacks.
function Document:_live_roots()
  local roots = {}
  if self.root then roots[#roots + 1] = self.root end
  if self._group_root and self._group_root ~= EMPTY_ROOT then
    roots[#roots + 1] = self._group_root
  end
  for root in pairs(self._roots) do roots[#roots + 1] = root end
  for _, root in ipairs(self._undo) do
    if root ~= EMPTY_ROOT then roots[#roots + 1] = root end
  end
  for _, root in ipairs(self._redo) do
    if root ~= EMPTY_ROOT then roots[#roots + 1] = root end
  end
  return roots
end

--- Walk every node reachable from `roots`, filling the shared visited sets.
-- Returns what this call found *for the first time*, so a second call with
-- the same `seen` attributes retention to the roots it was given (current
-- tree vs history). Iterative: an unbalanced tree never overflows the stack.
function Document:_mark(roots, seen)
  seen = seen or { nodes = {}, pieces = {}, segments = {} }
  local found = {
    nodes = 0, pieces = 0, segments = 0, segment_bytes = 0,
    newline_entries = 0, ranges = {},
  }
  local stack = {}
  for _, root in ipairs(roots) do
    if root then stack[#stack + 1] = root end
  end
  while #stack > 0 do
    local node = table.remove(stack)
    if not seen.nodes[node] then
      seen.nodes[node] = true
      found.nodes = found.nodes + 1
      local piece = node.piece
      if not seen.pieces[piece] then
        seen.pieces[piece] = true
        found.pieces = found.pieces + 1
        if piece.nl then found.newline_entries = found.newline_entries + #piece.nl end
        local segment = piece.buffer
        local entry = found.ranges[segment]
        if not entry then
          entry = { pieces = {}, ranges = {} }
          found.ranges[segment] = entry
        end
        entry.pieces[#entry.pieces + 1] = piece
        entry.ranges[#entry.ranges + 1] = { piece.start, piece.stop }
        if not seen.segments[segment] then
          seen.segments[segment] = true
          found.segments = found.segments + 1
          found.segment_bytes = found.segment_bytes + #segment.data
        end
      end
      if node.left then stack[#stack + 1] = node.left end
      if node.right then stack[#stack + 1] = node.right end
    end
  end
  return found
end

--- Counts and estimated bytes of the current tree.
function Document:stats()
  local found = self:_mark({ self.root })
  local length = self:len()
  local canonical = math.max(1, math.ceil(length / CHUNK))
  return {
    nodes = found.nodes,
    pieces = found.pieces,
    segments = found.segments,
    segment_bytes = found.segment_bytes,
    newline_entries = found.newline_entries,
    bytes = estimate(found),
    length = length,
    lines = self:line_count(),
    chunk = CHUNK,
    fragmentation = found.nodes / canonical,
  }
end

--- Estimated retention split between the current tree and every other live
-- root (undo/redo stacks, external checkpoints). Shared objects are counted
-- once, in the current tree first.
function Document:measure()
  local seen = { nodes = {}, pieces = {}, segments = {} }
  local current = self:_mark({ self.root }, seen)
  local history = self:_mark(self:_live_roots(), seen)
  local function summary(found)
    return {
      nodes = found.nodes,
      pieces = found.pieces,
      segments = found.segments,
      segment_bytes = found.segment_bytes,
      newline_entries = found.newline_entries,
      bytes = estimate(found),
    }
  end
  local result = { current = summary(current), history = summary(history) }
  result.total = {
    nodes = current.nodes + history.nodes,
    pieces = current.pieces + history.pieces,
    segments = current.segments + history.segments,
    segment_bytes = current.segment_bytes + history.segment_bytes,
    newline_entries = current.newline_entries + history.newline_entries,
    bytes = estimate(current) + estimate(history),
  }
  return result
end

--- One bounded window of current-tree coalescing.
--
-- The current tree is rebuilt for `opts.window_bytes` bytes at a time with
-- canonical CHUNK-sized pieces (fresh balancing priorities), which removes
-- the nodes accumulated by split/merge churn. History roots are untouched:
-- they keep their own shared nodes. The cursor persists across calls, so a
-- full pass is spread over many calls (idle-friendly); it wraps to 0 when
-- the end is reached.
function Document:defrag(opts)
  opts = opts or {}
  local window = math.max(CHUNK, opts.window_bytes or 262144)
  local length = self:len()
  if length == 0 then return { done = true, bytes = 0 } end
  local cursor = self._compact_cursor or 0
  if cursor >= length then cursor = 0 end
  local stop = math.min(length, cursor + window)
  local text = self:_range(cursor, stop)
  local segment = { data = text }
  local subtree
  for start = 1, #text, CHUNK do
    local piece = self:_new_piece(segment, start, math.min(#text, start + CHUNK - 1))
    subtree = self:_merge(subtree, make_node(piece, nil, nil, self:_next_priority()))
  end
  local left, rest = self:_split(self.root, cursor)
  local _, right = self:_split(rest, stop - cursor)
  self.root = self:_merge(self:_merge(left, subtree), right)
  local wrapped = stop >= length
  self._compact_cursor = wrapped and 0 or stop
  return { from = cursor, to = stop, bytes = #text, wrapped = wrapped }
end

--- Reclaim dead bytes of every live segment and drop unreferenced segments.
--
-- Marks all live roots (current tree, external checkpoints, undo/redo),
-- merges the byte ranges each segment still needs, and rewrites the pieces in
-- place when a segment retains less than it stores. A piece keeps its length,
-- so every tree aggregate stays valid and every snapshot (including roots
-- that are not the current tree) sees exactly the same text. Both the bytes
-- of one segment (`opts.max_segment_bytes`) and the bytes copied by one call
-- (`opts.max_bytes`) are bounded. A rebuilt segment keeps exactly its live
-- bytes, so it needs no work in the next call: the segments after the budget
-- are reached on later calls and the pass always makes progress.
function Document:compact_segments(opts)
  opts = opts or {}
  local max_segment_bytes = opts.max_segment_bytes or 1048576
  local max_bytes = opts.max_bytes or (4 * 1024 * 1024)
  local found = self:_mark(self:_live_roots())
  local result = {
    segments = 0, compacted = 0, skipped = 0, reclaimed = 0, pieces = 0, deferred = 0,
  }
  local processed = 0
  for segment, entry in pairs(found.ranges) do
    local total = #segment.data
    if processed >= max_bytes then
      result.deferred = result.deferred + 1
    else
      result.segments = result.segments + 1
      local ranges = entry.ranges
      table.sort(ranges, function(a, b)
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[2] < b[2]
      end)
      local merged = {}
      for _, range in ipairs(ranges) do
        local last = merged[#merged]
        if last and range[1] <= last[2] + 1 then
          if range[2] > last[2] then last[2] = range[2] end
        else
          merged[#merged + 1] = { range[1], range[2] }
        end
      end
      local live = 0
      for _, range in ipairs(merged) do live = live + range[2] - range[1] + 1 end
      if live < total then
        if total <= max_segment_bytes then
          local parts, bases = {}, {}
          local position = 0
          for index, range in ipairs(merged) do
            parts[#parts + 1] = segment.data:sub(range[1], range[2])
            bases[index] = position
            position = position + range[2] - range[1] + 1
          end
          local compacted = { data = table.concat(parts) }
          local function remap(offset)
            local lo, hi = 1, #merged
            while lo <= hi do
              local mid = math.floor((lo + hi) / 2)
              local range = merged[mid]
              if offset < range[1] then hi = mid - 1
              elseif offset > range[2] then lo = mid + 1
              else return bases[mid] + (offset - range[1]) + 1 end
            end
            return nil
          end
          for _, piece in ipairs(entry.pieces) do
            local size = piece.stop - piece.start
            local new_start = remap(piece.start)
            if new_start then
              piece.buffer = compacted
              piece.start = new_start
              piece.stop = new_start + size
              piece.nl = nil
              result.pieces = result.pieces + 1
            end
          end
          result.compacted = result.compacted + 1
          result.reclaimed = result.reclaimed + (total - position)
          processed = processed + total
        else
          result.skipped = result.skipped + 1
        end
      end
    end
  end
  return result
end

--- One bounded compaction unit: segment reclamation plus one defrag window.
-- Both parts can be disabled; both are bounded per call.
function Document:compact(opts)
  opts = opts or {}
  local result = {}
  if opts.segments ~= false then result.segments = self:compact_segments(opts) end
  if opts.defrag ~= false then result.defrag = self:defrag(opts) end
  return result
end

return M
