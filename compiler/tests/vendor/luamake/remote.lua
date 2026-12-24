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
-- describes, not who wrote them. A remote cache is therefore trusted only as
-- far as its server is, unless a shared secret is configured
-- (`--remote-cache-secret` / `--remote-cache-secret-file` /
-- `LUAMAKE_REMOTE_CACHE_SECRET`): then every envelope and index line carries
-- an HMAC-SHA256 tag and anything unsigned or forged is rejected. The secret
-- is symmetric - it authenticates the origin to holders of the secret only,
-- and it is not repudiable. See docs/luamake.md.
--
-- Transports:
--   * directory: any path or file://...; publish is a rename.
--   * http(s): GET to fetch and PUT to publish through curl (an external
--     tool, like the rest of luamake's network access).
--
-- A remote failure never fails a build: it is counted and the build goes on
-- with the local cache. Offline use is explicit (`offline = true`).

local util = require("luamake.util")
local sha256 = require("luamake.sha256")

local M = {}

local MAGIC = "luamake-remote-1"    -- legacy, unauthenticated
local MAGIC_AUTH = "luamake-remote-2" -- same payload plus an HMAC tag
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
--   secret     shared secret for origin authentication (HMAC-SHA256)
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
    secret = opts.secret,
    tmpdir = opts.tmpdir or "build/.remote-cache",
    stats = { gets = 0, hits = 0, puts = 0, errors = 0, auth_failures = 0,
      bytes_in = 0, bytes_out = 0, transfer_seconds = 0 },
  }, Remote)
end

--- True when entries from this remote are authenticated by a shared secret.
function Remote:authenticated()
  return self.secret ~= nil and self.secret ~= ""
end

-- Credentials embedded in a remote URL must never reach a log or a report.
local function redact_credentials(url)
  return (url:gsub("^(https?://)[^/@]+@", "%1***@"))
end

function Remote:describe()
  return self.kind .. " " .. redact_credentials(self.base)
    .. (self.readonly and " (read-only)" or "")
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

-- The tag covers the identity, the exact lengths and the payload: a forger
-- cannot move an object to another identity or splice lengths.
local function envelope_mac(secret, identity, meta, data, dep)
  return sha256.hmac_sha256(secret, "envelope\n" .. identity .. "\n"
    .. #meta .. " " .. #data .. " " .. #dep .. "\n" .. meta .. data .. dep)
end

--- Encode one local entry for the remote. meta is the local meta text.
-- With a secret the envelope carries an HMAC-SHA256 tag.
function M.encode(identity, meta, data, dep, secret)
  dep = dep or ""
  if secret and secret ~= "" then
    return MAGIC_AUTH .. " " .. identity .. " " .. #meta .. " " .. #data .. " " .. #dep
      .. " " .. envelope_mac(secret, identity, meta, data, dep)
      .. "\n" .. meta .. data .. dep
  end
  return MAGIC .. " " .. identity .. " " .. #meta .. " " .. #data .. " " .. #dep
    .. "\n" .. meta .. data .. dep
end

--- Decode a remote envelope. Returns { identity, meta, data, dep, authenticated }
-- or nil, reason. Only lengths, framing and (when a secret is configured) the
-- HMAC tag are checked here; the metadata hashes are verified by the cache
-- before anything is published. With a secret, legacy unsigned envelopes are
-- rejected ("unauthenticated").
function M.decode(text, secret)
  local header, rest = text:match("^([^\n]*)\n(.*)$")
  if not header then return nil, "truncated" end
  local magic = header:match("^(%S+)")
  local authenticated = false
  local identity, meta_len, data_len, dep_len, mac
  if magic == MAGIC_AUTH then
    identity, meta_len, data_len, dep_len, mac =
      header:match("^%S+ (%S+) (%d+) (%d+) (%d+) (%S+)$")
  elseif magic == MAGIC then
    identity, meta_len, data_len, dep_len =
      header:match("^%S+ (%S+) (%d+) (%d+) (%d+)$")
  else
    return nil, "format"
  end
  if not identity then return nil, "format" end
  if not identity:match("^[0-9a-f]+$") then return nil, "identity" end
  meta_len, data_len, dep_len = tonumber(meta_len), tonumber(data_len), tonumber(dep_len)
  if #rest ~= meta_len + data_len + dep_len then return nil, "length" end
  local meta = rest:sub(1, meta_len)
  local data = rest:sub(meta_len + 1, meta_len + data_len)
  local dep = rest:sub(meta_len + data_len + 1)
  if secret and secret ~= "" then
    if magic ~= MAGIC_AUTH or not mac or mac == "-" then
      return nil, "unauthenticated"
    end
    if not sha256.secure_equals(mac, envelope_mac(secret, identity, meta, data, dep)) then
      return nil, "bad mac"
    end
    authenticated = true
  end
  return {
    identity = identity,
    meta = meta,
    data = data,
    dep = dep,
    authenticated = authenticated,
  }
end

-- ---------------------------------------------------------------------------
-- index lines (identity markers per approximate key)
-- ---------------------------------------------------------------------------

--- One index line for an identity. With a secret the line is tagged, so a
-- malicious server cannot point a client at an identity it did not publish.
function M.index_encode(approx, identity, secret)
  if not secret or secret == "" then return identity end
  return identity .. " " .. sha256.hmac_sha256(secret, "index\n" .. approx .. "\n" .. identity)
end

--- Identities from one index text. Lines with a bad tag are ignored (counted
-- by the caller); with a secret, untagged legacy lines are ignored too.
function M.index_parse(approx, text, secret)
  local out = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local id, mac = line:match("^(%x+)%s*(%x*)$")
    if id and #id == 64 then
      if not secret or secret == "" then
        out[#out + 1] = id
      elseif #mac == 64
        and sha256.secure_equals(mac, sha256.hmac_sha256(secret, "index\n" .. approx .. "\n" .. id)) then
        out[#out + 1] = id
      end
    end
  end
  return out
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
  return string.format(
    "remote %s%s: %d get(s) %d hit(s), %d put(s), %d error(s), %d auth failure(s), %.1f KB in, %.1f KB out, %.2f s",
    self.kind, self:authenticated() and " (authenticated)" or " (unauthenticated)",
    s.gets, s.hits, s.puts, s.errors, s.auth_failures or 0,
    s.bytes_in / 1024, s.bytes_out / 1024, s.transfer_seconds)
end

M.Remote = Remote

-- ---------------------------------------------------------------------------
-- directory maintenance: inventory, expiry, storage budget
-- ---------------------------------------------------------------------------

-- The remote is a plain directory tree; HTTP remotes have no delete operation,
-- so maintenance is defined for directory remotes only (documented).
local function scan_objects(base)
  local cmd = "cd " .. util.shell_quote(base)
    .. " && find entries index -type f -print0 2>/dev/null"
    .. " | xargs -0 stat -c '%Y %s %n' 2>/dev/null"
  local out = util.exec_capture(cmd)
  if not out or out == "" then
    -- BSD/macOS stat
    cmd = "cd " .. util.shell_quote(base)
      .. " && find entries index -type f -print0 2>/dev/null"
      .. " | xargs -0 stat -f '%m %z %N' 2>/dev/null"
    out = util.exec_capture(cmd)
  end
  local files = {}
  for mtime, size, name in (out or ""):gmatch("(%d+) (%d+) ([^\n]+)") do
    files[#files + 1] = { mtime = tonumber(mtime), size = tonumber(size), name = name }
  end
  return files
end

--- Inventory of a directory remote: objects, bytes, oldest and newest age.
function M.remote_stats(base)
  base = base:gsub("^file:", "")
  local files = scan_objects(base)
  local total, oldest, newest = 0, nil, nil
  for _, f in ipairs(files) do
    total = total + f.size
    if not oldest or f.mtime < oldest then oldest = f.mtime end
    if not newest or f.mtime > newest then newest = f.mtime end
  end
  return { objects = #files, bytes = total, oldest = oldest, newest = newest }
end

--- Enforce expiry and a storage budget on a directory remote. Objects older
-- than max_age seconds are removed, then the oldest ones until the total is
-- within budget bytes. Returns { objects, removed, freed, remaining }.
function M.gc_directory(base, opts)
  opts = opts or {}
  base = base:gsub("^file:", "")
  if not util.is_dir(base) then return nil, "not a directory remote: " .. base end
  local now = os.time()
  local files = scan_objects(base)
  table.sort(files, function(a, b)
    if a.mtime ~= b.mtime then return a.mtime < b.mtime end
    return a.name < b.name
  end)
  local total = 0
  for _, f in ipairs(files) do total = total + f.size end
  local removed, freed = 0, 0
  local budget = tonumber(opts.budget) or 0
  local max_age = tonumber(opts.max_age)
  for _, f in ipairs(files) do
    local expired = max_age and (now - f.mtime) > max_age
    local over = budget > 0 and (total - freed) > budget
    if expired or over then
      if os.remove(util.join(base, f.name)) then
        removed = removed + 1
        freed = freed + f.size
      end
    end
  end
  -- Empty buckets and index directories are dead weight.
  util.exec("cd " .. util.shell_quote(base)
    .. " && find index entries -mindepth 1 -type d -empty -delete 2>/dev/null")
  return { objects = #files, removed = removed, freed = freed, remaining = total - freed }
end

return M
