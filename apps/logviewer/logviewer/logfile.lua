-- Log Viewer data layer: incremental, memory-bounded access to large files.
--
-- A sparse index stores the byte offset of every INDEX_STEP-th line, so a
-- million-line file costs a few thousand numbers instead of a million. Any
-- line is read on demand: seek to its checkpoint and scan forward at most
-- INDEX_STEP lines with a sequential handle. Appended data is consumed in
-- budgets, keeping the partial last line between reads.
--
-- Rotation and truncation are detected with an honest heuristic: the file is
-- re-opened by path and its size and first bytes are compared with what was
-- indexed. A rewrite that keeps the same prefix and grows cannot be told apart
-- from an append by pure Lua (documented, not papered over).

local M = {}

local INDEX_STEP = 1000
local CHUNK = 256 * 1024
local CACHE_LIMIT = 1024          -- entries
local CACHE_BYTES = 8 * 1024 * 1024 -- and bytes: a huge line cannot pin memory
local MAX_LINE = 1024 * 1024      -- longest line kept for display
local PREFIX = 64

M.INDEX_STEP = INDEX_STEP
M.CACHE_LIMIT = CACHE_LIMIT
M.CACHE_BYTES = CACHE_BYTES
M.MAX_LINE = MAX_LINE

local LogFile = {}
LogFile.__index = LogFile
M.LogFile = LogFile

--- Open a file for incremental reading.
function M.open(path)
  local handle, err = io.open(path, "rb")
  if not handle then return nil, err or ("cannot open " .. tostring(path)) end
  local seq = io.open(path, "rb")
  local self = setmetatable({
    path = path,
    handle = handle,
    seq_handle = seq,
    offset = 0,          -- bytes consumed (complete lines)
    partial = "",       -- head of the incomplete last line
    partial_len = 0,    -- its real length (partial is capped at MAX_LINE)
    total_lines = 0,
    index = { [1] = 0 },
    cache = {},
    cache_size = 0,
    cache_bytes = 0,
    seq_next = 1,
    seq_pending = "",   -- bytes read past a line end by the bounded reader
    levels = {},
    indexed_bytes = 0,
  }, LogFile)
  self.prefix = self:_read_prefix()
  return self
end

function LogFile:_read_prefix()
  local probe = io.open(self.path, "rb")
  if not probe then return self.prefix end
  local prefix = probe:read(PREFIX) or ""
  probe:close()
  return prefix
end

--- Bytes indexed so far / total size.
function LogFile:indexed()
  return self.offset, self:size()
end

--- Current size of the file on disk (0 when it is gone).
function LogFile:size()
  local probe = io.open(self.path, "rb")
  if not probe then return 0 end
  local size = probe:seek("end") or 0
  probe:close()
  return size
end

function LogFile:line_count()
  return self.total_lines
end

--- Drop everything and start over from the beginning of the file.
function LogFile:reset()
  self.handle:seek("set", 0)
  self.seq_handle:seek("set", 0)
  self.offset = 0
  self.partial = ""
  self.partial_len = 0
  self.total_lines = 0
  self.index = { [1] = 0 }
  self.cache = {}
  self.cache_size = 0
  self.cache_bytes = 0
  self.seq_next = 1
  self.seq_pending = ""
  self.levels = {}
  self.prefix = self:_read_prefix()
  self.generation = (self.generation or 0) + 1
end

--- Detect what happened to the file since the last read:
-- "same", "appended", "truncated", "rotated" or "vanished".
function LogFile:detect()
  local probe = io.open(self.path, "rb")
  if not probe then return "vanished" end
  local prefix = probe:read(PREFIX) or ""
  local size = probe:seek("end") or 0
  probe:close()
  if prefix ~= self.prefix then return "rotated" end
  if size < self.offset then return "truncated" end
  if size > self.offset then return "appended" end
  return "same"
end

-- Count one complete line. line_end is the absolute byte offset just after
-- its newline (0-based), i.e. the start of the next line.
function LogFile:_count_line(line, tally, line_end)
  self.total_lines = self.total_lines + 1
  if tally and line then
    local level = M.detect_level(line)
    if level then self.levels[level] = (self.levels[level] or 0) + 1 end
  end
  if self.total_lines % INDEX_STEP == 0 then
    self.index[self.total_lines + 1] = line_end
  end
end

-- Consume one chunk: count complete lines, record checkpoints and (when
-- asked) tally the level of each complete line. The carried partial line is
-- concatenated once per chunk, never once per line, and its retained head is
-- capped at MAX_LINE so one gigantic line cannot grow without bound.
function LogFile:_consume(chunk, tally)
  local base = self.offset
  local position = 1
  if #self.partial > 0 then
    local newline = chunk:find("\n", 1, true)
    if not newline then
      self:_keep_partial(chunk)
      self.offset = base + #chunk
      return
    end
    self:_count_line(self.partial .. chunk:sub(1, newline - 1), tally, base + newline)
    self.partial, self.partial_len = "", 0
    position = newline + 1
  end
  while true do
    local newline = chunk:find("\n", position, true)
    if not newline then break end
    -- no substring per line unless the level is actually needed
    self:_count_line(tally and chunk:sub(position, newline - 1) or nil, tally, base + newline)
    position = newline + 1
  end
  self:_keep_partial(chunk:sub(position))
  self.offset = base + #chunk
  self.indexed_bytes = self.offset
end

function LogFile:_keep_partial(text)
  self.partial_len = self.partial_len + #text
  if #self.partial < MAX_LINE then
    local room = MAX_LINE - #self.partial
    self.partial = self.partial .. text:sub(1, room)
  end
end

--- Read at most budget bytes of appended data. Returns bytes read, state.
-- tally also counts the log level of every complete line (one extra pass).
function LogFile:refresh(budget, tally)
  local state = self:detect()
  if state == "rotated" or state == "truncated" then self:reset() end
  if state == "vanished" then return 0, state end
  budget = budget or CHUNK
  local read = 0
  self.handle:seek("set", self.offset)
  while read < budget do
    local chunk = self.handle:read(math.min(CHUNK, budget - read))
    if not chunk or chunk == "" then break end
    read = read + #chunk
    self:_consume(chunk, tally)
  end
  return read, state
end

-- Read one line from the sequential handle, keeping at most max_len bytes and
-- preserving the bytes read past the newline for the next call, so a line of
-- any length costs bounded memory and never desynchronizes the handle.
function LogFile:_seq_line(max_len)
  max_len = max_len or MAX_LINE
  local pending = self.seq_pending
  local parts, kept, total = {}, 0, 0
  local function keep(s)
    total = total + #s
    if kept < max_len then
      local take = math.min(#s, max_len - kept)
      parts[#parts + 1] = s:sub(1, take)
      kept = kept + take
    end
  end
  while true do
    local newline = pending:find("\n", 1, true)
    if newline then
      keep(pending:sub(1, newline - 1))
      self.seq_pending = pending:sub(newline + 1)
      return table.concat(parts) .. (total > max_len and "…" or "")
    end
    keep(pending)
    local chunk = self.seq_handle:read(CHUNK)
    if not chunk then
      self.seq_pending = ""
      if total == 0 then return nil end
      return table.concat(parts) .. (total > max_len and "…" or "")
    end
    pending = chunk
  end
end

--- Read a line on demand (1-based). Sequential access is one read per line;
-- random access seeks to the nearest checkpoint first.
function LogFile:line(index)
  if index < 1 or index > self.total_lines then return nil end
  local cached = self.cache[index]
  if cached then return cached end
  if self.seq_next ~= index then
    local checkpoint = math.floor((index - 1) / INDEX_STEP) * INDEX_STEP + 1
    local offset = self.index[checkpoint]
    if not offset then return nil end
    self.seq_handle:seek("set", offset)
    self.seq_pending = ""
    self.seq_next = checkpoint
  end
  local text
  while self.seq_next <= index do
    text = self:_seq_line()
    if not text then return nil end
    self.seq_next = self.seq_next + 1
  end
  -- Bounded cache: by entries and by bytes, so huge lines cannot pin memory.
  if self.cache_size >= CACHE_LIMIT or self.cache_bytes >= CACHE_BYTES then
    self.cache = {}
    self.cache_size = 0
    self.cache_bytes = 0
  end
  self.cache[index] = text
  self.cache_size = self.cache_size + 1
  self.cache_bytes = self.cache_bytes + #text
  return text
end

function LogFile:close()
  if self.handle then self.handle:close(); self.handle = nil end
  if self.seq_handle then self.seq_handle:close(); self.seq_handle = nil end
end

-- ---------------------------------------------------------------------------
-- levels and JSON lines
-- ---------------------------------------------------------------------------

M.LEVELS = { trace = 1, debug = 2, info = 3, warn = 4, error = 5, fatal = 6 }
M.LEVEL_NAMES = { "trace", "debug", "info", "warn", "error", "fatal" }

local ALIASES = {
  trace = "trace", trc = "trace", t = "trace",
  debug = "debug", dbg = "debug", d = "debug",
  info = "info", information = "info", notice = "info", i = "info",
  warn = "warn", warning = "warn", w = "warn",
  error = "error", err = "error", e = "error",
  fatal = "fatal", critical = "fatal", crit = "fatal", panic = "fatal", f = "fatal",
  severe = "error",
}

--- Normalize a level token ("WARNING", "warn", "E") to a level name.
function M.normalize_level(token)
  if type(token) == "number" then
    return M.LEVEL_NAMES[math.max(1, math.min(#M.LEVEL_NAMES, token))]
  end
  token = tostring(token or ""):lower()
  return ALIASES[token]
end

local PATTERNS = {
  { "fatal", "fatal" }, { "error", "error" }, { "warn", "warn" },
  { "info", "info" }, { "debug", "debug" }, { "trace", "trace" },
}

--- Best-effort level from a raw line: the most severe bracketed or
--- word-bounded token wins ("[ERROR]", "level=warn", "WARN ...").
function M.detect_level(text)
  text = tostring(text or "")
  local best
  for _, entry in ipairs(PATTERNS) do
    local token, level = entry[1], entry[2]
    local found = text:lower():find(token, 1, true)
    if found then
      -- a token inside a word (e.g. "information") does not count
      local before = found > 1 and text:sub(found - 1, found - 1) or ""
      local after = text:sub(found + #token, found + #token)
      if not before:match("%a") and not after:match("%a") then
        if not best or M.LEVELS[level] > M.LEVELS[best] then best = level end
      end
    end
  end
  return best
end

--- Parse a JSON Lines entry: returns a table or nil.
function M.parse_json(text)
  text = tostring(text or "")
  if text:sub(1, 1) ~= "{" then return nil end
  local ok, value = pcall(require("termlib.json").decode, text)
  if ok and type(value) == "table" then return value end
  return nil
end

--- Level of a line honoring JSON Lines when enabled.
function M.line_level(text, json)
  if json then
    local entry = M.parse_json(text)
    if entry then
      local level = M.normalize_level(entry.level or entry.severity or entry.lvl or entry.loglevel)
      if level then return level, entry end
    end
  end
  return M.detect_level(text), nil
end

--- Compact JSON Lines rendering: "time LEVEL message" (falls back to raw).
function M.format_json(text)
  local entry = M.parse_json(text)
  if not entry then return text end
  local parts = {}
  local time = entry.time or entry.timestamp or entry.ts or entry.datetime
  if time then parts[#parts + 1] = tostring(time) end
  local level = M.normalize_level(entry.level or entry.severity or entry.lvl or entry.loglevel)
  if level then parts[#parts + 1] = level:upper() end
  local message = entry.message or entry.msg or entry.text or entry.event
  if message ~= nil then parts[#parts + 1] = tostring(message) end
  if #parts == 0 then return text end
  return table.concat(parts, " ")
end

return M
