-- luamake: optional remote object cache.
--
-- The remote stores the same entry as the local cache (metadata, object and
-- depfile) as one immutable envelope named by the action identity:
--
--   entries/<aa>/<identity>.entry    one envelope per artifact
--   index/<aa>/<approx>             identity list per approximate key
--
-- It is untrusted input. Every downloaded envelope is parsed as data (never
-- code), its identity must match the request and its artifact hashes must
-- match the metadata before it is published into the local cache. Integrity
-- is not authenticity: SHA-256 proves the bytes are the ones the metadata
-- describes, not who wrote them; a remote cache is trusted as far as its
-- server is.
--
-- Transports:
--   * directory: any path or file://...; publish is a rename.
--   * http(s): GET to fetch and PUT to publish through curl (an external
--     tool, like the rest of luamake's network access).
--
-- A remote failure never fails a build: it is counted and the build goes on
-- with the local cache. Offline use is explicit (`offline = true`).

local util = require("luamake.util")

local M = {}

local MAGIC = "luamake-remote-1"
local DEFAULT_TIMEOUT = 5
local DEFAULT_MAX_BYTES = 64 * 1024 * 1024

local Remote = {}
Remote.__index = Remote

--- opts:
--   base       "https://host/path", "file:///path" or a plain directory
--   timeout    seconds per transfer (default 5)
--   max_bytes  largest accepted object (default 64 MiB)
--   readonly   never publish
--   offline    never contact the remote
--   tmpdir     directory for HTTP transfers (required for http)
function M.new(opts)
  opts = opts or {}
  local base = opts.base
  if not base or base == "" then return nil end
  local kind = "dir"
  if base:match("^https?://") then
    kind = "http"
  elseif base:match("^file://") then
    base = base:gsub("^file:", "")
  end
  if #base > 1 and base:sub(-1) == "/" then base = base:sub(1, -2) end
  return setmetatable({
    base = base,
    kind = kind,
    timeout = tonumber(opts.timeout) or DEFAULT_TIMEOUT,
    max_bytes = tonumber(opts.max_bytes) or DEFAULT_MAX_BYTES,
    readonly = opts.readonly or false,
    offline = opts.offline or false,
    tmpdir = opts.tmpdir or "build/.remote-cache",
    stats = { gets = 0, hits = 0, puts = 0, errors = 0,
      bytes_in = 0, bytes_out = 0, transfer_seconds = 0 },
  }, Remote)
end

function Remote:describe()
  return self.kind .. " " .. self.base .. (self.readonly and " (read-only)" or "")
end

function Remote:_rel(rel)
  if self.kind == "http" then return self.base .. "/" .. rel end
  return util.join(self.base, rel)
end

--- Path of one entry envelope in the remote layout.
function M.entry_path(identity)
  return "entries/" .. identity:sub(1, 2) .. "/" .. identity .. ".entry"
end

--- Path of one approximate-key index in the remote layout.
function M.index_path(approx)
  return "index/" .. approx:sub(1, 2) .. "/" .. approx
end

-- ---------------------------------------------------------------------------
-- envelope (one immutable object per entry)
-- ---------------------------------------------------------------------------

--- Encode one local entry for the remote. meta is the local meta text.
function M.encode(identity, meta, data, dep)
  dep = dep or ""
  return MAGIC .. " " .. identity .. " " .. #meta .. " " .. #data .. " " .. #dep
    .. "\n" .. meta .. data .. dep
end

--- Decode a remote envelope. Returns { identity, meta, data, dep } or nil,
-- reason. Only lengths and framing are checked here; the metadata hashes are
-- verified by the cache before anything is published.
function M.decode(text)
  local header, rest = text:match("^([^\n]*)\n(.*)$")
  if not header then return nil, "truncated" end
  local magic, identity, meta_len, data_len, dep_len =
    header:match("^(%S+) (%S+) (%d+) (%d+) (%d+)$")
  if magic ~= MAGIC then return nil, "format" end
  if not identity:match("^[0-9a-f]+$") then return nil, "identity" end
  meta_len, data_len, dep_len = tonumber(meta_len), tonumber(data_len), tonumber(dep_len)
  if #rest ~= meta_len + data_len + dep_len then return nil, "length" end
  return {
    identity = identity,
    meta = rest:sub(1, meta_len),
    data = rest:sub(meta_len + 1, meta_len + data_len),
    dep = rest:sub(meta_len + data_len + 1),
  }
end

-- ---------------------------------------------------------------------------
-- transports
-- ---------------------------------------------------------------------------

--- Read one object. Returns text or nil, reason ("miss", "offline",
-- "too large", "error").
function Remote:get(rel)
  if self.offline then return nil, "offline" end
  -- One transport error marks the remote unreachable for this process: a
  -- dead server must not cost a timeout per file.
  if self.unreachable then return nil, "error" end
  self.stats.gets = self.stats.gets + 1
  if self.kind == "dir" then
    local path = self:_rel(rel)
    local text = util.read_file(path)
    if not text then return nil, "miss" end
    if #text > self.max_bytes then return nil, "too large" end
    self.stats.hits = self.stats.hits + 1
    self.stats.bytes_in = self.stats.bytes_in + #text
    return text
  end
  util.mkdir_p(self.tmpdir)
  local out = util.join(self.tmpdir, "get-" .. tostring({}):match("0x(%x+)") .. ".tmp")
  local command = "curl -fsS --max-time " .. self.timeout
    .. " -o " .. util.shell_quote(out)
    .. " -w '%{time_total}' " .. util.shell_quote(self:_rel(rel))
    .. " 2>/dev/null; echo __EXIT__:$?"
  local result = util.exec_capture(command) or ""
  local seconds, code = result:match("^(.-)__EXIT__:(%d+)")
  code = tonumber(code) or -1
  self.stats.transfer_seconds = self.stats.transfer_seconds + (tonumber(seconds) or 0)
  if code ~= 0 then
    os.remove(out)
    if code == 22 then return nil, "miss" end -- HTTP error (404 among them)
    self.stats.errors = self.stats.errors + 1
    self.unreachable = true
    return nil, "error"
  end
  local text = util.read_file(out)
  os.remove(out)
  if not text then return nil, "miss" end
  if #text > self.max_bytes then return nil, "too large" end
  self.stats.hits = self.stats.hits + 1
  self.stats.bytes_in = self.stats.bytes_in + #text
  return text
end

--- Write one object. Returns true or false, reason ("readonly", "offline",
-- "too large", "error").
function Remote:put(rel, text)
  if self.readonly then return false, "readonly" end
  if self.offline then return false, "offline" end
  if self.unreachable then return false, "error" end
  if #text > self.max_bytes then return false, "too large" end
  self.stats.puts = self.stats.puts + 1
  if self.kind == "dir" then
    local path = self:_rel(rel)
    util.mkdir_p(util.dirname(path))
    local tmp = path .. ".tmp." .. tostring(os.time())
      .. "." .. tostring(math.random(1000000))
    util.write_file(tmp, text)
    if not util.exists(tmp) then return false, "error" end
    if not os.rename(tmp, path) then
      os.remove(tmp)
      return false, "error"
    end
    self.stats.bytes_out = self.stats.bytes_out + #text
    return true
  end
  util.mkdir_p(self.tmpdir)
  local tmp = util.join(self.tmpdir, "put-" .. tostring({}):match("0x(%x+)") .. ".tmp")
  util.write_file(tmp, text)
  if not util.exists(tmp) then return false, "error" end
  local command = "curl -fsS --max-time " .. self.timeout
    .. " -X PUT --data-binary @" .. util.shell_quote(tmp)
    .. " -o /dev/null -w '%{time_total}' " .. util.shell_quote(self:_rel(rel))
    .. " 2>/dev/null; echo __EXIT__:$?"
  local result = util.exec_capture(command) or ""
  os.remove(tmp)
  local seconds, code = result:match("^(.-)__EXIT__:(%d+)")
  code = tonumber(code) or -1
  self.stats.transfer_seconds = self.stats.transfer_seconds + (tonumber(seconds) or 0)
  if code ~= 0 then
    self.stats.errors = self.stats.errors + 1
    self.unreachable = true
    return false, "error"
  end
  self.stats.bytes_out = self.stats.bytes_out + #text
  return true
end

--- One line for build reports.
function Remote:report()
  local s = self.stats
  return string.format("remote %s: %d get(s) %d hit(s), %d put(s), %d error(s), %.1f KB in, %.1f KB out, %.2f s",
    self.kind, s.gets, s.hits, s.puts, s.errors,
    s.bytes_in / 1024, s.bytes_out / 1024, s.transfer_seconds)
end

M.Remote = Remote

return M
