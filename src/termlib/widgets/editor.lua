-- TermLib: advanced text editor.
-- Multi-line editing with selection, undo/redo and extensible highlighting.
--   editor = tui.editor{
--     text = "print('hi')",
--     highlight = function(line, line_no) return { { start = 1, stop = 5, style = "bold cyan" } } end,
--   }
-- Highlight spans use byte offsets in the line and style specs/objects.
--
-- Storage: the text lives in an indexed hybrid document
-- (termlib.document_indexed), a persistent treap of pieces with a line
-- index. Cursors and selections stay in (line, grapheme column) pairs and
-- byte offsets are derived through the document. Undo keeps one O(1)
-- checkpoint (treap root) per step, so a snapshot never copies the text.

local Widget = require("termlib.widget")
local unicode = require("termlib.unicode")
local document_indexed = require("termlib.document_indexed")

local Editor = Widget.extend()
Editor.__name = "Editor"

local function copy_cursor(c)
  return c and { line = c.line, col = c.col } or nil
end

local function copy_cursor_with_anchor(c)
  local copy = copy_cursor(c)
  if copy and c.anchor then copy.anchor = copy_cursor(c.anchor) end
  return copy
end

local function copy_secondaries(list)
  local out = {}
  for _, c in ipairs(list or {}) do out[#out + 1] = copy_cursor_with_anchor(c) end
  return out
end

local function same_position(a, b)
  return a and b and a.line == b.line and a.col == b.col
end

function Editor:init(opts)
  opts = opts or {}
  self.super.init(self, opts)
  self.max_undo = opts.max_undo or 200
  -- Byte budget of the undo/redo roots (nil disables it). When it is
  -- exceeded, compact() discards the oldest history entries first.
  self.max_undo_bytes = opts.max_undo_bytes
  if self.max_undo_bytes == nil then self.max_undo_bytes = 8 * 1024 * 1024 end
  self.auto_compact = opts.auto_compact
  if self.auto_compact == nil then self.auto_compact = true end
  self.compact_every = opts.compact_every or 256
  self.defrag_window = opts.defrag_window or 262144
  self.max_segment_bytes = opts.max_segment_bytes or 4 * 1024 * 1024
  self._edits_since_compact = 0
  self.tab_width = opts.tab_width or 2
  self.indent_width = opts.indent_width or self.tab_width
  self.tab_inserts = opts.tab_inserts or false
  self.show_numbers = opts.show_numbers or false
  self.wrap = opts.wrap or false
  self.highlight = opts.highlight
  self.on_change = opts.on_change
  self.readonly = opts.readonly or false
  self.focusable = true
  self.undo_stack = {}
  self.redo_stack = {}
  self.anchor = nil
  self.secondary = {}
  self.folds = {} -- start line -> last hidden line
  self.bookmarks = {} -- line -> true
  self.scroll = 1
  self.scroll_x = 0
  self.cursor = { line = 1, col = 1 }
  self._cache = {}
  self.doc = document_indexed.new("")
  self.doc:set_undo_limit(0) -- the widget keeps its own root checkpoints
  self:set_text(opts.text or opts.value or "", true)
end

--- Replace the whole text. The document object is reused in place so old
-- undo checkpoints stay valid (nodes are persistent; buffers only grow).
function Editor:set_text(text, silent)
  text = tostring(text or "")
  -- detect and preserve the dominant line ending
  if text:find("\r\n", 1, true) then
    self.eol = "\r\n"
    text = text:gsub("\r\n", "\n")
  else
    self.eol = self.eol or "\n"
  end
  text = text:gsub("\t", string.rep(" ", self.tab_width))
  self.doc:replace(0, self.doc:len(), text)
  self.cursor = { line = 1, col = 1 }
  self.secondary = {}
  self.anchor = nil
  local old_undo, old_redo = self.undo_stack, self.redo_stack
  self.undo_stack = {}
  self.redo_stack = {}
  for _, state in ipairs(old_undo) do self:_release_root(state.root) end
  for _, state in ipairs(old_redo) do self:_release_root(state.root) end
  self._cache = {}
  self._edits_since_compact = 0
  self._saved_text = text
  if not silent then self:invalidate() end
end

function Editor:text()
  return self.doc:text()
end

--- Number of logical lines (the indexed document is the storage).
function Editor:_line_count()
  return self.doc:line_count()
end

--- Text of one logical line.
function Editor:_line_text(line_no)
  return self.doc:line(line_no) or ""
end

--- 0-based byte offset of a (line, grapheme column) position; defaults to
-- the primary cursor. Public bridge for services such as LSP.
function Editor:byte_offset(line_no, col)
  return self:_offset(line_no or self.cursor.line, col or self.cursor.col)
end

--- Byte offset of a 1-based line and 1-based grapheme column.
function Editor:_offset(line_no, col)
  line_no = math.max(1, math.min(line_no or 1, self:_line_count()))
  local start = self.doc:line_offset(line_no) or 0
  return start + self:_byte_col(line_no, col or 1)
end

--- Byte length of the first `col - 1` grapheme clusters of a line.
function Editor:_byte_col(line_no, col)
  local clusters = self:_clusters(line_no)
  local bytes = 0
  for i = 1, math.min(col - 1, #clusters) do bytes = bytes + #clusters[i] end
  return bytes
end

--- The indexed document backing this editor (read-only use).
function Editor:document()
  return self.doc
end

--- Document text with its original line ending restored.
function Editor:raw_text()
  local eol = self.eol or "\n"
  if eol == "\n" then return self:text() end
  return (self:text():gsub("\n", eol))
end

--- True when the file changed on disk since the last load/save.
-- Compares the normalized file contents with the saved text: the heavy
-- lifting stays in the C string comparison instead of a Lua byte loop.
function Editor:changed_on_disk(path)
  local f = io.open(path, "rb")
  if not f then return false end
  local data = f:read("*a")
  f:close()
  if data:find("\r\n", 1, true) then data = data:gsub("\r\n", "\n") end
  return data ~= (self._saved_text or "")
end

--- Atomically write the document (temp file + rename), preserving the EOL.
function Editor:save(path)
  local tmp = path .. ".termlib-tmp"
  local f, err = io.open(tmp, "wb")
  if not f then return false, err end
  f:write(self:raw_text())
  f:close()
  local ok, rename_err = os.rename(tmp, path)
  if not ok then
    os.remove(tmp)
    return false, rename_err
  end
  self._saved_text = self:text()
  return true
end

--- Find plain text from the cursor (wraps around), select the match and
-- return line, column.
--- Byte offset -> (line, column in grapheme clusters).
function Editor:_offset_position(offset)
  local line_no = self.doc:line_of_offset(offset)
  local start = self.doc:line_offset(line_no) or 0
  return line_no, unicode.len((self.doc:line(line_no) or ""):sub(1, offset - start)) + 1
end

function Editor:search(query, from_cursor)
  if not query or query == "" then return nil end
  local init = from_cursor and self:_offset(self.cursor.line, self.cursor.col) or 0
  local match_start = self.doc:find_plain(query, init)
  if not match_start then match_start = self.doc:find_plain(query, 0) end -- wrap
  if not match_start then return nil end
  local match_end = match_start + #query
  local line, col = self:_offset_position(match_start)
  local end_line, end_col = self:_offset_position(match_end)
  self:select_range(line, col, end_line, end_col)
  return line, col
end

--- Every non-overlapping occurrence of `query` as { start, stop } byte offsets.
-- Only the persistent document structure is walked: nothing is copied.
function Editor:_match_ranges(query)
  local ranges = {}
  local init = 0
  while true do
    local start = self.doc:find_plain(query, init)
    if not start then break end
    ranges[#ranges + 1] = { start, start + #query }
    init = start + #query
  end
  return ranges
end

--- One selection per byte range: the first is primary, the rest are cursors.
function Editor:_select_ranges(ranges)
  self.secondary = {}
  for index, range in ipairs(ranges) do
    local line1, col1 = self:_offset_position(range[1])
    local line2, col2 = self:_offset_position(range[2])
    if index == 1 then
      self.anchor = { line = line1, col = col1 }
      self.cursor = { line = line2, col = col2 }
    else
      self.secondary[#self.secondary + 1] = {
        line = line2, col = col2, anchor = { line = line1, col = col1 },
      }
    end
  end
  self:_clamp()
end

--- Replace every occurrence of a plain-text query (one undo step).
-- The document is edited in place through its persistent structure, one
-- multi-cursor edit over all matches: it is never copied as a whole.
-- Returns the number of replacements.
function Editor:replace_all(query, replacement)
  if not query or query == "" then return 0 end
  replacement = replacement or ""
  local ranges = self:_match_ranges(query)
  if #ranges == 0 then return 0 end
  self:_select_ranges(ranges)
  self:_run_multi(function()
    if replacement ~= "" then
      self:_insert_one(replacement)
    else
      self:_snapshot()
      self:_delete_selection_raw()
    end
  end, true)
  return #ranges
end

--- Select every occurrence of the current selection (or of the word under
-- the cursor) as one cursor each (Ctrl+Shift+L in common editors).
-- Returns the number of selections.
function Editor:select_all_occurrences()
  local needle
  if self:_selection() then
    needle = self:selected_text()
  else
    local clusters = self:_clusters(self.cursor.line)
    local from = self.cursor.col
    local function word_char(i) return clusters[i] and clusters[i]:match("[%w_]") end
    if not word_char(from) then from = from - 1 end
    if not word_char(from) then return 0 end
    local first, last = from, from
    while first > 1 and word_char(first - 1) do first = first - 1 end
    while word_char(last + 1) do last = last + 1 end
    needle = table.concat(clusters, "", first, last)
  end
  if not needle or needle == "" or needle:find("\n", 1, true) then return 0 end
  local ranges = self:_match_ranges(needle)
  if #ranges < 2 then return #ranges end
  self:_select_ranges(ranges)
  self:_dedupe_cursors()
  self:invalidate()
  return #ranges
end

function Editor:_clusters(line_no)
  local line = self:_line_text(line_no)
  local cached = self._cache[line_no]
  if cached and cached.text == line then return cached.list end
  local list = unicode.split(line)
  self._cache[line_no] = { text = line, list = list }
  return list
end

function Editor:_line_len(line_no)
  return #self:_clusters(line_no)
end

function Editor:_clamp()
  local count = self:_line_count()
  local function clamp_cursor(c)
    c.line = math.max(1, math.min(count, c.line))
    c.col = math.max(1, math.min(self:_line_len(c.line) + 1, c.col))
  end
  clamp_cursor(self.cursor)
  if self.anchor then clamp_cursor(self.anchor) end
  for _, c in ipairs(self.secondary or {}) do
    clamp_cursor(c)
    if c.anchor then clamp_cursor(c.anchor) end
  end
end

--- Apply an operation to every cursor, last position first so earlier
-- offsets stay valid. One undo snapshot covers the whole multi-cursor edit.
function Editor:_run_multi(fn, notify)
  local entries = { { cursor = self.cursor, anchor = self.anchor, primary = true } }
  for _, c in ipairs(self.secondary or {}) do
    entries[#entries + 1] = { cursor = c, anchor = c.anchor }
  end
  table.sort(entries, function(a, b)
    if a.cursor.line ~= b.cursor.line then return a.cursor.line > b.cursor.line end
    return a.cursor.col > b.cursor.col
  end)
  local saved_suppress = self._suppress_snapshot
  local saved_in_multi = self._in_multi
  self._in_multi = true
  for index, entry in ipairs(entries) do
    self.cursor = entry.cursor
    self.anchor = entry.anchor
    self._suppress_snapshot = index > 1 or saved_suppress
    fn()
    entry.cursor, entry.anchor = self.cursor, self.anchor
    if not entry.primary then entry.cursor.anchor = entry.anchor end
  end
  self._suppress_snapshot = saved_suppress
  self._in_multi = saved_in_multi
  self.secondary = {}
  for _, entry in ipairs(entries) do
    if entry.primary then
      self.cursor, self.anchor = entry.cursor, entry.anchor
    else
      self.secondary[#self.secondary + 1] = entry.cursor
    end
  end
  self:_dedupe_cursors()
  self:_clamp()
  if notify then self:_changed() else self:invalidate() end
  self:_maybe_compact()
end

function Editor:_dedupe_cursors()
  local seen = { [self.cursor.line .. ":" .. self.cursor.col] = true }
  local kept = {}
  for _, c in ipairs(self.secondary or {}) do
    local key = c.line .. ":" .. c.col
    if not seen[key] then
      seen[key] = true
      kept[#kept + 1] = c
    end
  end
  self.secondary = kept
end

--- One bounded compaction unit, safe to call from an idle handler.
-- It (1) reclaims dead bytes of the live segments, (2) coalesces one window
-- of the current tree when it is fragmented, and (3) trims the undo/redo
-- history to `max_undo_bytes`, oldest entries first. Every part is bounded:
-- the call never blocks for the whole document. Returns a report.
function Editor:compact(opts)
  opts = opts or {}
  local doc = self.doc
  local report = {}
  report.segments = doc:compact_segments{
    max_segment_bytes = opts.max_segment_bytes or self.max_segment_bytes,
  }
  local stats = doc:stats()
  local canonical = math.max(1, math.ceil(stats.length / stats.chunk))
  report.stats = stats
  if opts.force_defrag or stats.nodes > 2 * canonical then
    report.defrag = doc:defrag{ window_bytes = opts.window_bytes or self.defrag_window }
  end
  -- The budget is checked last: defrag moves the pieces it replaced from the
  -- current tree into the history-only set, so only a measurement taken after
  -- it attributes the retained bytes correctly.
  if self.max_undo_bytes then
    local measure = doc:measure()
    local guard = 0
    local keep_one = self.max_undo_bytes > 0
    -- Policy: discard the oldest half of the undo history first (never the
    -- current text), then the oldest redo entries; repeat until the budget is
    -- met or no history is left. A non-zero budget keeps at least one undo
    -- step: a single checkpoint can exceed it and that is reported, not
    -- silently emptied.
    while measure.history.bytes > self.max_undo_bytes and guard < 64 do
      guard = guard + 1
      if #self.undo_stack > (keep_one and 1 or 0) then
        self:_drop_undo(math.max(1, math.floor(#self.undo_stack / 2)))
      elseif #self.redo_stack > 0 then
        self:_drop_redo(math.max(1, math.floor(#self.redo_stack / 2)))
      else
        break
      end
      measure = doc:measure()
    end
    report.history_bytes = measure.history.bytes
  end
  return report
end

function Editor:_maybe_compact()
  if not self.auto_compact then return end
  if self._edits_since_compact < self.compact_every then return end
  self._edits_since_compact = 0
  self:compact()
end

--- Drop a root from the document registry once no stack keeps it.
function Editor:_release_root(root)
  if not root then return end
  for _, stack in ipairs({ self.undo_stack, self.redo_stack }) do
    for _, state in ipairs(stack) do
      if state.root == root then return end
    end
  end
  self.doc:release(root)
end

function Editor:_drop_undo(count)
  for _ = 1, count do
    local state = table.remove(self.undo_stack, 1)
    if state then self:_release_root(state.root) end
  end
end

function Editor:_drop_redo(count)
  for _ = 1, count do
    local state = table.remove(self.redo_stack, 1)
    if state then self:_release_root(state.root) end
  end
end

function Editor:_snapshot()
  if self._suppress_snapshot then return end
  local state = {
    root = self.doc:checkpoint(),
    cursor = copy_cursor(self.cursor),
    anchor = copy_cursor(self.anchor),
    secondary = copy_secondaries(self.secondary),
  }
  self.undo_stack[#self.undo_stack + 1] = state
  if #self.undo_stack > self.max_undo then self:_drop_undo(1) end
  local old_redo = self.redo_stack
  self.redo_stack = {}
  for _, dropped in ipairs(old_redo) do self:_release_root(dropped.root) end
  self._edits_since_compact = self._edits_since_compact + 1
end

function Editor:_restore(state)
  self.doc:restore(state.root)
  self.cursor = copy_cursor(state.cursor)
  self.anchor = copy_cursor(state.anchor)
  self.secondary = copy_secondaries(state.secondary)
  self._cache = {}
  self:_clamp()
  self:_changed()
end

function Editor:_changed()
  if self._in_multi then self:invalidate(); return end
  if self.on_change then self.on_change(self:text()) end
  self:invalidate()
end

--- Ordered selection (start, finish) or nil.
function Editor:_selection()
  if not self.anchor then return nil end
  local a, b = self.anchor, self.cursor
  if a.line > b.line or (a.line == b.line and a.col > b.col) then a, b = b, a end
  if a.line == b.line and a.col == b.col then return nil end
  return a, b
end

function Editor:selected_text()
  local a, b = self:_selection()
  if not a then return "" end
  local start = self:_offset(a.line, a.col)
  local stop = self:_offset(b.line, b.col)
  if stop <= start then return "" end
  return self.doc:slice(start, stop)
end

function Editor:_delete_selection_raw()
  local a, b = self:_selection()
  if not a then return false end
  local start = self:_offset(a.line, a.col)
  local stop = self:_offset(b.line, b.col)
  if stop > start then self.doc:delete(start, stop - start) end
  self.cursor = { line = a.line, col = a.col }
  self.anchor = nil
  return true
end

function Editor:insert(text)
  if self.readonly or text == nil or text == "" then return end
  self:_run_multi(function() self:_insert_one(text) end, true)
end

function Editor:_insert_one(text)
  self:_snapshot()
  self:_delete_selection_raw()
  local offset = self:_offset(self.cursor.line, self.cursor.col)
  self.doc:insert(offset, text)
  local newlines, last = 0, 1
  for position in text:gmatch("()\n") do
    newlines = newlines + 1
    last = position + 1
  end
  if newlines == 0 then
    self.cursor.col = self.cursor.col + unicode.len(text)
  else
    self.cursor.line = self.cursor.line + newlines
    self.cursor.col = unicode.len(text:sub(last)) + 1
  end
  self:_clamp()
  self:_changed()
end

--- One indentation step: spaces only (tabs are expanded when text is loaded).
function Editor:_indent_unit()
  return string.rep(" ", self.indent_width or self.tab_width or 2)
end

--- Leading spaces of a line.
function Editor:_indent_of(line_no)
  return (self:_line_text(line_no):match("^[ ]*")) or ""
end

local AUTO_INDENT_OPENERS = { ["{"] = true, ["("] = true, ["["] = true, [":"] = true }

function Editor:_newline_one()
  local indent = self:_indent_of(self.cursor.line)
  local before = self:_line_text(self.cursor.line)
    :sub(1, self:_byte_col(self.cursor.line, self.cursor.col))
  local extra = ""
  local last = before:match("%S$")
  if last and AUTO_INDENT_OPENERS[last] then extra = self:_indent_unit() end
  self:_insert_one("\n" .. indent .. extra)
end

function Editor:newline()
  if self.readonly then return end
  self:_run_multi(function() self:_newline_one() end, true)
end

--- Remove one indentation step from the current line of every cursor.
function Editor:outdent()
  if self.readonly then return end
  self:_run_multi(function()
    local line_no = self.cursor.line
    local text = self:_line_text(line_no)
    local width = #(text:match("^[ ]*") or "")
    local remove = math.min(width, self.indent_width or self.tab_width or 2)
    if remove > 0 then
      self:_snapshot()
      local offset = self.doc:line_offset(line_no) or 0
      self.doc:delete(offset, remove)
      local length = self:_line_len(line_no) + 1
      self.cursor.col = math.max(1, math.min(self.cursor.col - remove, length))
      if self.anchor then
        self.anchor.col = math.max(1, math.min(self.anchor.col - remove, length))
      end
      self:_changed()
    end
  end, true)
end

function Editor:backspace()
  if self.readonly then return end
  self:_run_multi(function() self:_backspace_one() end, true)
end

function Editor:_backspace_one()
  if self:_selection() then
    self:_snapshot()
    self:_delete_selection_raw()
    self:_changed()
    return
  end
  self:_snapshot()
  if self.cursor.col > 1 then
    local clusters = self:_clusters(self.cursor.line)
    local cluster = clusters[self.cursor.col - 1] or ""
    local offset = self:_offset(self.cursor.line, self.cursor.col - 1)
    self.doc:delete(offset, #cluster)
    self.cursor.col = self.cursor.col - 1
  elseif self.cursor.line > 1 then
    local prev_len = self:_line_len(self.cursor.line - 1)
    local offset = (self.doc:line_offset(self.cursor.line) or 0) - 1
    self.doc:delete(offset, 1) -- the newline joining both lines
    self.cursor.line = self.cursor.line - 1
    self.cursor.col = prev_len + 1
  else
    table.remove(self.undo_stack)
    return
  end
  self:_clamp()
  self:_changed()
end

function Editor:delete_forward()
  if self.readonly then return end
  self:_run_multi(function() self:_delete_forward_one() end, true)
end

function Editor:_delete_forward_one()
  if self:_selection() then
    self:_snapshot()
    self:_delete_selection_raw()
    self:_changed()
    return
  end
  self:_snapshot()
  if self.cursor.col <= self:_line_len(self.cursor.line) then
    local clusters = self:_clusters(self.cursor.line)
    local cluster = clusters[self.cursor.col] or ""
    local offset = self:_offset(self.cursor.line, self.cursor.col)
    self.doc:delete(offset, #cluster)
  elseif self.cursor.line < self:_line_count() then
    local offset = (self.doc:line_offset(self.cursor.line + 1) or 0) - 1
    self.doc:delete(offset, 1) -- the newline joining both lines
  else
    table.remove(self.undo_stack)
    return
  end
  self:_clamp()
  self:_changed()
end

-- ---------------------------------------------------------------------------
-- folding (view state, never part of the document or its history)
-- ---------------------------------------------------------------------------

--- Fold end for a line hidden by a fold, or nil: returns start, stop.
function Editor:fold_containing(line)
  for start, stop in pairs(self.folds) do
    if line > start and line <= stop then return start, stop end
  end
  return nil
end

local function indent_width(text)
  return #(text:match("^[ \t]*") or "")
end

--- Fold the block starting at `line` (default: cursor line): every following
-- line indented deeper than it, blank lines included while the block
-- continues. Returns the last hidden line, or nil when there is nothing to
-- fold.
function Editor:fold(line)
  line = line or self.cursor.line
  local count = self:_line_count()
  if line >= count then return nil end
  local base = indent_width(self:_line_text(line))
  local last, index = line, line + 1
  while index <= count do
    local text = self:_line_text(index)
    if text:match("^%s*$") then
      index = index + 1 -- a blank line belongs to the block if it continues
    elseif indent_width(text) > base then
      last = index
      index = index + 1
    else
      break
    end
  end
  if last == line then return nil end
  self.folds[line] = last
  self:invalidate()
  return last
end

--- Unfold the block starting at `line` (default: cursor line).
function Editor:unfold(line)
  line = line or self.cursor.line
  local had = self.folds[line]
  self.folds[line] = nil
  if had then self:invalidate() end
  return had
end

--- Fold when unfolded, unfold when folded. Returns true when now folded.
function Editor:toggle_fold(line)
  line = line or self.cursor.line
  if self.folds[line] then
    self:unfold(line)
    return false
  end
  return self:fold(line) ~= nil
end

--- Sorted fold start lines.
function Editor:folded_lines()
  local list = {}
  for start in pairs(self.folds) do list[#list + 1] = start end
  table.sort(list)
  return list
end

--- Drop every fold.
function Editor:clear_folds()
  self.folds = {}
  self:invalidate()
end

--- Toggle a bookmark on `line` (default: cursor line). Returns true when set.
function Editor:toggle_bookmark(line)
  line = line or self.cursor.line
  if self.bookmarks[line] then
    self.bookmarks[line] = nil
    self:invalidate()
    return false
  end
  self.bookmarks[line] = true
  self:invalidate()
  return true
end

--- Sorted bookmarked lines.
function Editor:bookmark_lines()
  local list = {}
  for line in pairs(self.bookmarks) do list[#list + 1] = line end
  table.sort(list)
  return list
end

--- Move the cursor to the next (direction 1) or previous (-1) bookmark,
-- wrapping around. Returns the target line or nil when there is none.
function Editor:goto_bookmark(direction)
  local list = self:bookmark_lines()
  if #list == 0 then return nil end
  local line = self.cursor.line
  local target
  if (direction or 1) > 0 then
    for _, candidate in ipairs(list) do
      if candidate > line then target = candidate; break end
    end
    target = target or list[1]
  else
    for index = #list, 1, -1 do
      if list[index] < line then target = list[index]; break end
    end
    target = target or list[#list]
  end
  self:goto_line(target, 1)
  return target
end

--- Drop every bookmark.
function Editor:clear_bookmarks()
  self.bookmarks = {}
  self:invalidate()
end

function Editor:_move(line, col, extend)
  -- A hidden line cannot hold the cursor: navigating to it unfolds the block.
  local fold_start = self:fold_containing(line)
  if fold_start then self.folds[fold_start] = nil end
  if extend then
    self.anchor = self.anchor or copy_cursor(self.cursor)
  else
    self.anchor = nil
  end
  self.cursor.line = line
  self.cursor.col = col
  self:_clamp()
  self:invalidate()
end

function Editor:move_left(extend)
  self:_run_multi(function() self:_move_left_one(extend) end)
end

function Editor:_move_left_one(extend)
  local line, col = self.cursor.line, self.cursor.col
  if col > 1 then
    col = col - 1
  elseif line > 1 then
    line = line - 1
    col = self:_line_len(line) + 1
  end
  self:_move(line, col, extend)
end

function Editor:move_right(extend)
  self:_run_multi(function() self:_move_right_one(extend) end)
end

function Editor:_move_right_one(extend)
  local line, col = self.cursor.line, self.cursor.col
  if col <= self:_line_len(line) then
    col = col + 1
  elseif line < self:_line_count() then
    line = line + 1
    col = 1
  end
  self:_move(line, col, extend)
end

function Editor:move_up(extend)
  self:_run_multi(function() self:_move_vertical(-1, extend) end)
end

function Editor:move_down(extend)
  self:_run_multi(function() self:_move_vertical(1, extend) end)
end

function Editor:move_home(extend)
  self:_run_multi(function() self:_move(self.cursor.line, 1, extend) end)
end

function Editor:move_end(extend)
  self:_run_multi(function() self:_move(self.cursor.line, self:_line_len(self.cursor.line) + 1, extend) end)
end

function Editor:move_word_left(extend)
  self:_run_multi(function() self:_move_word_left_one(extend) end)
end

function Editor:_move_word_left_one(extend)
  local line, col = self.cursor.line, self.cursor.col
  local list = self:_clusters(line)
  while col > 1 and list[col - 1]:match("%s") do col = col - 1 end
  while col > 1 and not list[col - 1]:match("%s") do col = col - 1 end
  if col == 1 and line > 1 then
    line = line - 1
    col = self:_line_len(line) + 1
  end
  self:_move(line, col, extend)
end

function Editor:move_word_right(extend)
  self:_run_multi(function() self:_move_word_right_one(extend) end)
end

function Editor:_move_word_right_one(extend)
  local line, col = self.cursor.line, self.cursor.col
  local list = self:_clusters(line)
  while col <= #list and not list[col]:match("%s") do col = col + 1 end
  while col <= #list and list[col]:match("%s") do col = col + 1 end
  if col > #list and line < self:_line_count() then
    line = line + 1
    col = 1
  end
  self:_move(line, col, extend)
end

function Editor:select_all()
  local count = self:_line_count()
  self.anchor = { line = 1, col = 1 }
  self.cursor = { line = count, col = self:_line_len(count) + 1 }
  self:invalidate()
end

--- Move the cursor to a 1-based line/grapheme column.
function Editor:goto_line(line, col, extend)
  if extend then
    self.anchor = self.anchor or copy_cursor(self.cursor)
  else
    self.anchor = nil
  end
  line = line or 1
  -- A hidden line cannot hold the cursor: unfold the block that hides it.
  local fold_start = self:fold_containing(line)
  if fold_start then self.folds[fold_start] = nil end
  self.cursor = { line = line, col = col or 1 }
  self:_clamp()
  self:invalidate()
end

--- Select a range (1-based lines and grapheme columns, end exclusive).
function Editor:select_range(line1, col1, line2, col2)
  self.anchor = { line = line1 or 1, col = col1 or 1 }
  self.cursor = { line = line2 or line1 or 1, col = col2 or col1 or 1 }
  self:_clamp()
  self:invalidate()
end

-- ---------------------------------------------------------------------------
-- multiple cursors and column selection
-- ---------------------------------------------------------------------------

--- Add one cursor on the line `delta` away, keeping the column and, when a
-- selection is active, the same selection shape (a vertical/column block as
-- it grows). Returns true when a cursor was added.
function Editor:add_cursor_vertical(delta)
  local count = self:_line_count()
  local line = self.cursor.line + delta
  if line < 1 or line > count then return false end
  local target = {
    line = line,
    col = math.min(self.cursor.col, self:_line_len(line) + 1),
  }
  if self.anchor then
    local anchor_line = math.max(1, math.min(count, self.anchor.line + delta))
    target.anchor = {
      line = anchor_line,
      col = math.min(self.anchor.col, self:_line_len(anchor_line) + 1),
    }
  end
  self.secondary = self.secondary or {}
  self.secondary[#self.secondary + 1] = target
  self:_dedupe_cursors()
  self:invalidate()
  return true
end

--- Materialize a rectangular selection between a fixed corner and the
-- current one: one selection per line, so edits, undo and rendering reuse the
-- same multi-cursor machinery as any other cursor.
function Editor:_rebuild_block(line, col)
  local corner = self._block_anchor
  if not corner then return end
  local from, to = math.min(corner.line, line), math.max(corner.line, line)
  local col_a, col_b = math.min(corner.col, col), math.max(corner.col, col)
  self.secondary = {}
  self.anchor, self.cursor = nil, nil
  for line_no = from, to do
    local limit = self:_line_len(line_no) + 1
    local selection = {
      line = line_no,
      col = math.min(col_b, limit),
      anchor = { line = line_no, col = math.min(col_a, limit) },
    }
    if line_no == line then
      self.cursor = { line = selection.line, col = selection.col }
      self.anchor = selection.anchor
    else
      self.secondary[#self.secondary + 1] = selection
    end
  end
  self:_dedupe_cursors()
  self:invalidate()
end

--- Find `needle` (plain text) from a position, wrapping around the document.
-- Only single-line needles are searched line by line (no whole-document copy).
function Editor:_find_occurrence(needle, from_line, from_col)
  local count = self:_line_count()
  for step = 0, count - 1 do
    local line_no = ((from_line - 1 + step) % count) + 1
    local text = self:_line_text(line_no)
    local init = 1
    if step == 0 then init = self:_byte_col(line_no, from_col) + 1 end
    local found = text:find(needle, init, true)
    if found then
      return line_no, unicode.len(text:sub(1, found - 1)) + 1
    end
  end
  return nil
end

--- Select the word under the cursor, or add the next occurrence of the
-- current selection as another cursor (Ctrl+D in common editors).
function Editor:select_next_occurrence()
  local a, b = self:_selection()
  if not a then
    local clusters = self:_clusters(self.cursor.line)
    local from = self.cursor.col
    local function word_char(i) return clusters[i] and clusters[i]:match("[%w_]") end
    if not word_char(from) then from = from - 1 end
    if not word_char(from) then return false end
    local first, last = from, from
    while first > 1 and word_char(first - 1) do first = first - 1 end
    while word_char(last + 1) do last = last + 1 end
    self.anchor = { line = self.cursor.line, col = first }
    self.cursor = { line = self.cursor.line, col = last + 1 }
    self:invalidate()
    return true
  end
  local needle = self:selected_text()
  if needle == "" or needle:find("\n", 1, true) then return false end
  -- Search after the furthest selection so repeated presses advance.
  local last = b
  for _, c in ipairs(self.secondary or {}) do
    local stop = c.anchor and (c.line > c.anchor.line
      or (c.line == c.anchor.line and c.col >= c.anchor.col)) and c or c.anchor
    if stop and (stop.line > last.line
      or (stop.line == last.line and stop.col > last.col)) then
      last = stop
    end
  end
  local line_no, col = self:_find_occurrence(needle, last.line, last.col)
  if not line_no then return false end
  local target = {
    line = line_no,
    col = col + unicode.len(needle),
    anchor = { line = line_no, col = col },
  }
  self.secondary = self.secondary or {}
  self.secondary[#self.secondary + 1] = target
  self:_dedupe_cursors()
  self:invalidate()
  return true
end

function Editor:undo()
  local state = table.remove(self.undo_stack)
  if not state then return end
  self.redo_stack[#self.redo_stack + 1] = {
    root = self.doc:checkpoint(),
    cursor = copy_cursor(self.cursor),
    anchor = copy_cursor(self.anchor),
    secondary = copy_secondaries(self.secondary),
  }
  self:_restore(state)
end

function Editor:redo()
  local state = table.remove(self.redo_stack)
  if not state then return end
  self.undo_stack[#self.undo_stack + 1] = {
    root = self.doc:checkpoint(),
    cursor = copy_cursor(self.cursor),
    anchor = copy_cursor(self.anchor),
    secondary = copy_secondaries(self.secondary),
  }
  self:_restore(state)
end

function Editor:preferred_size(max_w, max_h)
  local w = 0
  local count = self:_line_count()
  for i = 1, count do
    w = math.max(w, unicode.strwidth(self:_line_text(i)))
    if max_w and w >= max_w then w = max_w; break end
  end
  if self.show_numbers then w = w + #tostring(count) + 1 end
  return math.min(w, max_w or math.huge), math.min(math.max(1, count), max_h or math.huge)
end

function Editor:on_key(event)
  local key = event.key
  local shift = event.shift
  if event.ctrl and event.alt then
    if key == "up" then self:add_cursor_vertical(-1); return true end
    if key == "down" then self:add_cursor_vertical(1); return true end
  end
  if event.ctrl then
    if key == "z" then self:undo(); return true end
    if key == "y" then self:redo(); return true end
    if key == "a" then self:select_all(); return true end
    if key == "d" then self:select_next_occurrence(); return true end
    if key == "home" then self:_move(1, 1, shift); return true end
    if key == "end" then
      local count = self:_line_count()
      self:_move(count, self:_line_len(count) + 1, shift)
      return true
    end
    if key == "left" then self:move_word_left(shift); return true end
    if key == "right" then self:move_word_right(shift); return true end
    return false
  end
  if key == "escape" then
    if #(self.secondary or {}) > 0 or self.anchor then
      self.secondary = {}
      self.anchor = nil
      self:invalidate()
      return true
    end
    return false
  end
  if key == "left" then self:move_left(shift)
  elseif key == "right" then self:move_right(shift)
  elseif key == "up" then self:move_up(shift)
  elseif key == "down" then self:move_down(shift)
  elseif key == "home" then self:move_home(shift)
  elseif key == "end" then self:move_end(shift)
  elseif key == "pageup" then
    for _ = 1, math.max(1, self.h - 1) do self:move_up(shift) end
  elseif key == "pagedown" then
    for _ = 1, math.max(1, self.h - 1) do self:move_down(shift) end
  elseif key == "enter" then self:newline()
  elseif key == "tab" then
    if shift then self:outdent(); return true end
    if not self.tab_inserts then return false end
    self:insert(self:_indent_unit())
  elseif key == "backspace" then self:backspace()
  elseif key == "delete" then self:delete_forward()
  elseif event.text and event.text ~= "" and not event.alt then
    self:insert(event.text)
  else
    return false
  end
  return true
end

function Editor:on_paste(event)
  self:insert(event.text or "")
  return true
end

function Editor:on_mouse(event)
  if event.button == "left" and (event.action == "press" or event.action == "drag") then
    local gutter = self.show_numbers and (#tostring(self:_line_count()) + 1) or 0
    local line, col
    if self.wrap and self._visible_rows then
      local row = self._visible_rows[event.y - self.y + 1]
      if not row then return true end
      line = row.line
      local clusters = self:_clusters(line)
      local target = math.max(0, event.x - self.x - gutter)
      col = row.from
      local acc = 0
      while col <= #clusters and acc + math.max(1, unicode.strwidth(clusters[col])) <= target do
        acc = acc + math.max(1, unicode.strwidth(clusters[col]))
        col = col + 1
      end
    else
      line = math.max(1, math.min(self:_line_count(), self.scroll + (event.y - self.y)))
      local target = math.max(0, event.x - self.x - gutter + self.scroll_x)
      local clusters = self:_clusters(line)
      col = 1
      local acc = 0
      while col <= #clusters and acc + math.max(1, unicode.strwidth(clusters[col])) <= target do
        acc = acc + math.max(1, unicode.strwidth(clusters[col]))
        col = col + 1
      end
    end
    if event.action == "press" then
      self.anchor = nil
      self._block_anchor = nil
      if event.alt then
        -- Alt+click/drag starts a rectangular (column) selection.
        self._block_anchor = { line = line, col = col }
        self.secondary = {}
        self.cursor = { line = line, col = col }
      elseif event.ctrl then
        -- Ctrl+click adds a cursor instead of moving the only one.
        self.secondary = self.secondary or {}
        self.secondary[#self.secondary + 1] = { line = line, col = col }
      else
        self.secondary = {}
        self.cursor = { line = line, col = col }
      end
      if self.app then self.app:capture_mouse(self) end
    elseif self._block_anchor then
      self:_rebuild_block(line, col)
    else
      self.anchor = self.anchor or copy_cursor(self.cursor)
      self.cursor = { line = line, col = col }
    end
    self:invalidate()
    return true
  end
  if event.button == "wheel_up" then
    self.scroll = math.max(1, self.scroll - 3)
    self:invalidate()
    return true
  elseif event.button == "wheel_down" then
    self.scroll = self.scroll + 3
    self:invalidate()
    return true
  end
  return false
end

--- Visual chunks of a logical line at the current text width.
function Editor:_wrap_chunks(line_no, text_w)
  if not text_w then
    local gutter = self.show_numbers and (#tostring(self:_line_count()) + 1) or 0
    text_w = math.max(1, self.w - gutter)
  end
  local clusters = self:_clusters(line_no)
  local chunks = {}
  local col = 1
  repeat
    local width, stop = 0, col - 1
    while stop < #clusters do
      local cell = math.max(1, unicode.strwidth(clusters[stop + 1]))
      if width + cell > text_w then break end
      width = width + cell
      stop = stop + 1
    end
    if stop == col - 1 and stop < #clusters then stop = col end -- at least one cluster
    if stop < #clusters then
      -- Word-aware: break after the last whitespace of the chunk so a word is
      -- split only when it does not fit on a line of its own.
      for index = stop, col, -1 do
        local cluster = clusters[index]
        if cluster == " " or cluster == "\t" then
          stop = index
          break
        end
      end
    end
    chunks[#chunks + 1] = { from = col, to = stop + 1 }
    col = stop + 1
  until col > #clusters or #chunks > 100000
  if #chunks == 0 then chunks[1] = { from = 1, to = 2 } end
  return chunks
end

function Editor:_move_vertical(delta, extend)
  -- Vertical movement skips folded blocks: down enters after the fold, up
  -- lands on its header.
  local function skip_folds(target)
    local start, stop = self:fold_containing(target)
    if not start then return target end
    if delta > 0 then return math.min(stop + 1, self:_line_count()) end
    return start
  end
  if not self.wrap then
    return self:_move(skip_folds(self.cursor.line + delta), self.cursor.col, extend)
  end
  local line, col = self.cursor.line, self.cursor.col
  local chunks = self:_wrap_chunks(line)
  local index = 1
  for i, chunk in ipairs(chunks) do
    if col >= chunk.from and col < chunk.to then index = i; break end
    if col >= chunk.from then index = i end
  end
  local offset = col - chunks[index].from
  local target_line, target_chunk
  if delta > 0 then
    if index < #chunks then
      target_line, target_chunk = line, chunks[index + 1]
    elseif line < self:_line_count() then
      target_line = line + 1
      target_chunk = self:_wrap_chunks(target_line)[1]
    end
  else
    if index > 1 then
      target_line, target_chunk = line, chunks[index - 1]
    elseif line > 1 then
      target_line = line - 1
      local previous = self:_wrap_chunks(target_line)
      target_chunk = previous[#previous]
    end
  end
  if not target_line then
    return self:_move(line, col, extend)
  end
  local skipped = skip_folds(target_line)
  if skipped ~= target_line then
    target_line = skipped
    local visible = self:_wrap_chunks(target_line)
    target_chunk = delta > 0 and visible[1] or visible[#visible]
  end
  self:_move(target_line, math.min(target_chunk.from + offset, target_chunk.to), extend)
end

function Editor:draw(screen)
  if self.w <= 0 or self.h <= 0 then return end
  local count = self:_line_count()
  local digits = self.show_numbers and #tostring(count) or 0
  local gutter = self.show_numbers and (digits + 1) or 0
  local text_w = math.max(1, self.w - gutter)

  if self.cursor.line < self.scroll then self.scroll = self.cursor.line end
  if self.cursor.line >= self.scroll + self.h then self.scroll = self.cursor.line - self.h + 1 end

  if not self.wrap then
    local list = self:_clusters(self.cursor.line)
    local prefix = table.concat(list, "", 1, self.cursor.col - 1)
    local cursor_x = unicode.strwidth(prefix)
    if cursor_x < self.scroll_x then self.scroll_x = cursor_x end
    if cursor_x >= self.scroll_x + text_w then self.scroll_x = cursor_x - text_w + 1 end
    self.scroll_x = math.max(0, self.scroll_x)
  else
    self.scroll_x = 0
  end

  local base = self:style_of(self.focused and "editor_focused" or "editor")
  local num_st = self:style_of("editor_gutter")
  local sel_st = self:style_of("editor_selection")
  local cursor_screen_x, cursor_screen_y

  local cursor_entries = {
    { line = self.cursor.line, col = self.cursor.col, anchor = self.anchor, primary = true },
  }
  for _, c in ipairs(self.secondary or {}) do
    cursor_entries[#cursor_entries + 1] = { line = c.line, col = c.col, anchor = c.anchor }
  end
  local function ordered_selection(entry)
    if not entry.anchor then return nil end
    local a, b = entry.anchor, entry
    if a.line > b.line or (a.line == b.line and a.col > b.col) then a, b = b, a end
    if a.line == b.line and a.col == b.col then return nil end
    return a, b
  end

  -- Visual rows: one per logical line, or wrapped chunks when wrap is on.
  local rows = {}
  if self.wrap then
    local line_no = self.scroll
    while #rows < self.h and line_no <= count do
      for _, chunk in ipairs(self:_wrap_chunks(line_no, text_w)) do
        rows[#rows + 1] = { line = line_no, from = chunk.from, to = chunk.to }
        if #rows >= self.h then break end
      end
      line_no = (self.folds[line_no] or line_no) + 1
    end
    -- Keep the cursor line on screen even when earlier lines wrap a lot.
    local visible = false
    for _, row in ipairs(rows) do if row.line == self.cursor.line then visible = true end end
    if not visible then
      self.scroll = self.cursor.line
      rows = {}
      local current = self.cursor.line
      while #rows < self.h and current <= count do
        for _, chunk in ipairs(self:_wrap_chunks(current, text_w)) do
          rows[#rows + 1] = { line = current, from = chunk.from, to = chunk.to }
          if #rows >= self.h then break end
        end
        current = (self.folds[current] or current) + 1
      end
    end
  else
    local line_no = self.scroll
    local fold_start = self:fold_containing(line_no)
    if fold_start then line_no = fold_start end
    while #rows < self.h and line_no <= count do
      rows[#rows + 1] = { line = line_no, from = 1, to = math.huge }
      line_no = (self.folds[line_no] or line_no) + 1
    end
  end
  self._visible_rows = rows

  screen:push_clip(self.x, self.y, self.w, self.h)
  for index, row in ipairs(rows) do
    local line_no, from_col, to_col = row.line, row.from, row.to
    local line = self:_line_text(line_no)
    local y = self.y + index - 1
    if self.show_numbers and from_col == 1 then
      screen:print(self.x, y, string.format("%" .. digits .. "d", line_no), num_st)
      local marker = self.folds[line_no] and "▸" or (self.bookmarks[line_no] and "*" or " ")
      screen:print(self.x + digits, y, marker, num_st)
    end
    local text_x = self.x + gutter - self.scroll_x
    local clusters = self:_clusters(line_no)
    local last_col = math.min(to_col - 1, #clusters)
    local visible_text
    if from_col == 1 and last_col >= #clusters then
      visible_text = line -- cached cluster table is not needed for a full line
    else
      visible_text = table.concat(clusters, "", from_col, last_col)
    end
    screen:print(text_x, y, visible_text, base)

    local function draw_cols(from, to, st)
      from = math.max(from, from_col)
      to = math.min(to, to_col)
      if to <= from then return end
      local offset = 0
      if from > from_col then
        offset = unicode.strwidth(table.concat(clusters, "", from_col, from - 1))
      end
      screen:print(text_x + offset, y, table.concat(clusters, "", from, to - 1), st)
    end

    if self.highlight then
      local spans = self.highlight(line, line_no)
      for _, span in ipairs(spans or {}) do
        local span_from = unicode.len(line:sub(1, math.max(0, span.start - 1))) + 1
        local span_to = span_from + unicode.len(line:sub(span.start, math.max(span.start - 1, span.stop)))
        draw_cols(span_from, span_to, span.style or "bold")
      end
    end

    for _, entry in ipairs(cursor_entries) do
      local sel_a, sel_b = ordered_selection(entry)
      if sel_a and line_no >= sel_a.line and line_no <= sel_b.line then
        local sel_from = line_no == sel_a.line and sel_a.col or 1
        local sel_to = line_no == sel_b.line and sel_b.col or (#clusters + 1)
        draw_cols(sel_from, sel_to, sel_st)
      end
    end

    for _, entry in ipairs(cursor_entries) do
      if line_no == entry.line and entry.col >= from_col and entry.col <= to_col then
        local cx = 0
        if entry.col > from_col then
          cx = unicode.strwidth(table.concat(clusters, "", from_col, entry.col - 1))
        end
        if entry.primary then
          cursor_screen_x = text_x + cx
          cursor_screen_y = y
        else
          -- Secondary cursors are drawn as a reversed cell: the terminal has
          -- only one hardware cursor.
          screen:print(text_x + cx, y, clusters[entry.col] or " ", "reverse")
        end
      end
    end
  end
  screen:pop_clip()

  if self.focused and cursor_screen_x then
    screen:set_cursor(
      math.max(self.x, math.min(self.x + self.w - 1, cursor_screen_x)),
      cursor_screen_y, true)
  end
end

return Editor
