-- luamake: content-addressed object cache.
--
-- The cache never guesses: an entry is only reused when the full action
-- identity matches. The identity is a SHA-256 digest over every semantically
-- relevant input (compiler identity, effective flags, source and transitive
-- header contents, module hashes, working-directory-sensitive settings).
--
-- Hash roles are kept separate:
--   * the 32-bit rolling hash detects change cheaply (optimization only);
--   * a 128-bit rolling digest summarizes input contents by default
--     (non-cryptographic but four independent lanes);
--   * SHA-256 is the cryptographic hash: entry identity, and artifact
--     integrity in --objcache-verify=sha256 mode.
--
-- Integrity is not authenticity: metadata and artifact live in the same
-- writable directory, so a writer that can rewrite both can forge an entry.
-- A shared cache is trusted input, not a security boundary.
--
-- Entries are written in a private temporary directory and published with a
-- single directory rename, so a concurrent reader sees either a complete
-- entry or nothing. Metadata is a plain line format parsed by this module,
-- never Lua code: a manipulated cache cannot execute anything.

local util = require("luamake.util")
local sha256 = require("luamake.sha256")
local fast = require("luamake.cache")

local M = {}

local FORMAT = "luamake-objcache-1"

-- ---------------------------------------------------------------------------
-- metadata (plain key/value lines)
-- ---------------------------------------------------------------------------

local function encode_meta(meta)
  local keys = {}
  for k in pairs(meta) do keys[#keys + 1] = k end
  table.sort(keys)
  local out = {}
  for _, k in ipairs(keys) do
    local v = meta[k]
    if type(v) == "number" then v = tostring(v) end
    if type(v) == "string" and not v:find("[\r\n]") then
      out[#out + 1] = k .. " " .. v
    end
  end
  return table.concat(out, "\n") .. "\n"
end

local NUMERIC = { version = true, ["artifact-size"] = true, ["depfile-size"] = true,
  created = true, accessed = true }

local function decode_meta(text)
  local meta = {}
  for line in (text or ""):gmatch("[^\n]+") do
    local k, v = line:match("^(%S+) (.*)$")
    if k then
      if NUMERIC[k] then
        local n = tonumber(v)
        if n then meta[k] = n end
      else
        meta[k] = v
      end
    end
  end
  if meta.version ~= 1 then return nil end
  return meta
end
M.encode_meta = encode_meta
M.decode_meta = decode_meta

-- ---------------------------------------------------------------------------
-- cache object
-- ---------------------------------------------------------------------------

local ObjCache = {}
ObjCache.__index = ObjCache

--- opts:
--   root      directory of the cache (default .luamake/objcache)
--   enabled   false disables reads and writes
--   readonly  reads and stats only, never writes
--   verify    "fast" (size + rolling hash, default) or "sha256"
--   budget    bytes, 0 or nil disables automatic trimming
--   portable  callers may refine identities themselves
--   remote    an optional luamake.remote instance (never required)
function M.new(opts)
  opts = opts or {}
  local self = setmetatable({
    root = opts.root or ".luamake/objcache",
    enabled = opts.enabled ~= false,
    readonly = opts.readonly or false,
    verify = opts.verify or "fast",
    budget = tonumber(opts.budget) or 0,
    remote = opts.remote,
    stats = { hits = 0, misses = 0, stores = 0, rejected = 0, bytes = 0, hits_bytes = 0 },
  }, ObjCache)
  return self
end

function ObjCache:objects_dir()
  return util.join(self.root, FORMAT .. "/objects")
end

function ObjCache:entry_dir(identity)
  return util.join(self:objects_dir(), identity:sub(1, 2), identity)
end

--- Full action identity from ordered key material lines.
function ObjCache:identity(parts)
  return sha256.sha256(FORMAT .. "\n" .. table.concat(parts, "\n") .. "\n")
end

--- Approximate identity: the material that is always available without a
-- previous depfile (flags, compiler identity, source content). It only
-- selects candidate entries; a candidate is reused only when its exact
-- identity, recomputed from its stored header closure, matches.
function ObjCache:approx_identity(parts)
  return sha256.sha256(FORMAT .. ":approx\n" .. table.concat(parts, "\n") .. "\n")
end

function ObjCache:index_dir(approx)
  return util.join(self.root, FORMAT .. "/index", approx:sub(1, 2), approx)
end

--- Register an entry under its approximate bucket (called on store).
function ObjCache:link_index(approx, identity)
  if self.readonly or not self.enabled then return end
  local dir = self:index_dir(approx)
  util.mkdir_p(dir)
  local marker = util.join(dir, identity)
  if not util.exists(marker) then
    util.write_file(marker, tostring(os.time()) .. "\n")
  end
end

--- Candidate identities for an approximate key, newest first.
function ObjCache:candidates(approx)
  local out = {}
  for _, file in ipairs(util.list_files(self:index_dir(approx))) do
    local id = util.basename(file)
    if #id == 64 and id:match("^[0-9a-f]+$") then
      local created = tonumber((util.read_file(file) or ""):match("%d+")) or 0
      out[#out + 1] = { identity = id, created = created }
    end
  end
  table.sort(out, function(a, b)
    if a.created ~= b.created then return a.created > b.created end
    return a.identity > b.identity
  end)
  return out
end

-- ---------------------------------------------------------------------------
-- remote cache (optional, untrusted, never fatal)
-- ---------------------------------------------------------------------------

--- Merge the remote index markers of one approximate key into the local
-- index. A miss is free. With an authenticated remote only correctly tagged
-- markers are accepted. Returns how many identities were added.
function ObjCache:remote_pull_index(approx)
  local remote = self.remote
  if not remote then return 0 end
  local text = remote:get(require("luamake.remote").index_path(approx))
  if not text then return 0 end
  local added = 0
  local parsed = require("luamake.remote").index_parse(approx, text, remote.secret)
  local seen = {}
  for _, id in ipairs(parsed) do
    seen[id] = true
    if not util.exists(util.join(self:index_dir(approx), id)) then
      self:link_index(approx, id)
      added = added + 1
    end
  end
  -- A line that did not survive authentication is a rejected input, not a
  -- silent miss.
  local lines = 0
  for _ in (text or ""):gmatch("[^\n]+") do lines = lines + 1 end
  if lines > #parsed then
    remote.stats.auth_failures = (remote.stats.auth_failures or 0) + (lines - #parsed)
  end
  return added
end

--- Append one identity to the remote index. Best effort: a concurrent update
-- can lose an entry, which only costs a future cache miss (identities are
-- content hashes, so a stale entry is never unsafe).
function ObjCache:remote_push_index(approx, identity)
  local remote = self.remote
  if not remote or remote.readonly or remote.offline then return false end
  local mod = require("luamake.remote")
  local path = mod.index_path(approx)
  local text = remote:get(path) or ""
  local kept, seen = {}, {}
  for _, id in ipairs(mod.index_parse(approx, text, remote.secret)) do
    if not seen[id] then
      seen[id] = true
      kept[#kept + 1] = mod.index_encode(approx, id, remote.secret)
    end
  end
  if seen[identity] then return true end
  kept[#kept + 1] = mod.index_encode(approx, identity, remote.secret)
  local out = table.concat(kept, "\n") .. "\n"
  if #out > 1024 * 1024 then
    -- Keep the index bounded: drop the oldest half (misses only, never unsafe).
    out = table.concat(kept, "\n", math.floor(#kept / 2) + 1) .. "\n"
  end
  return remote:put(path, out)
end

--- Fetch one entry from the remote and publish it locally when it validates:
-- identity, declared sizes, rolling hash and the SHA-256 digest must all
-- agree before anything enters the local cache.
function ObjCache:remote_fetch(identity, want_dep)
  local remote = self.remote
  if not remote or remote.offline then return false end
  local text = remote:get(require("luamake.remote").entry_path(identity))
  if not text then return false end
  local envelope, reason = require("luamake.remote").decode(text, remote.secret)
  if not envelope then
    if reason == "unauthenticated" or reason == "bad mac" then
      remote.stats.auth_failures = (remote.stats.auth_failures or 0) + 1
    end
    return false
  end
  if envelope.identity ~= identity then return false end
  local meta = decode_meta(envelope.meta)
  if not meta or meta.identity ~= identity then return false end
  if meta["artifact-size"] ~= #envelope.data then return false end
  if fast.hash(envelope.data) ~= meta["artifact-fast"] then return false end
  if meta["artifact-sha256"] and sha256.sha256(envelope.data) ~= meta["artifact-sha256"] then
    return false
  end
  if (meta["depfile-size"] or 0) ~= #envelope.dep then return false end
  if #envelope.dep > 0 and fast.hash(envelope.dep) ~= meta["depfile-fast"] then
    return false
  end
  local tmp = util.join(self.root, FORMAT .. "/tmp")
  util.mkdir_p(tmp)
  local obj_tmp = util.join(tmp, "remote-" .. identity .. ".obj")
  local dep_tmp = util.join(tmp, "remote-" .. identity .. ".dep")
  util.write_file(obj_tmp, envelope.data)
  if not util.exists(obj_tmp) then return false end
  if #envelope.dep > 0 then util.write_file(dep_tmp, envelope.dep) end
  local ok = pcall(self.store, self, identity, obj_tmp,
    #envelope.dep > 0 and dep_tmp or nil, { origin = "remote" })
  os.remove(obj_tmp)
  os.remove(dep_tmp)
  if not ok then return false end
  return self:lookup(identity, want_dep) ~= nil
end

--- Publish one locally stored entry to the remote. Best effort.
function ObjCache:remote_publish(identity)
  local remote = self.remote
  if not remote or remote.readonly or remote.offline then return false end
  local dir = self:entry_dir(identity)
  local meta = util.read_file(util.join(dir, "meta"))
  local data = util.read_file(util.join(dir, "data"))
  if not (meta and data) then return false end
  local dep = util.read_file(util.join(dir, "dep")) or ""
  return remote:put(require("luamake.remote").entry_path(identity),
    require("luamake.remote").encode(identity, meta, data, dep, remote.secret))
end

--- The stored depfile of an entry (used to recompute its exact identity).
function ObjCache:entry_depfile(identity)
  return util.read_file(util.join(self:entry_dir(identity), "dep"))
end

local function file_fast_hash(path)
  local data = util.read_file(path)
  if not data then return nil, nil end
  return fast.hash(data), #data
end

function ObjCache:read_meta(dir)
  return decode_meta(util.read_file(util.join(dir, "meta")))
end

local function valid_entry(self, dir, identity, want)
  local meta = self:read_meta(dir)
  if not meta or meta.identity ~= identity then return nil, "identity" end
  local data = util.read_file(util.join(dir, "data"))
  if not data then return nil, "missing object" end
  if #data ~= meta["artifact-size"] then return nil, "size" end
  if fast.hash(data) ~= meta["artifact-fast"] then return nil, "corrupt object" end
  if self.verify == "sha256" then
    if not meta["artifact-sha256"] then return nil, "no integrity digest" end
    if sha256.sha256(data) ~= meta["artifact-sha256"] then return nil, "integrity" end
  end
  if want == "dep" then
    local dep = util.read_file(util.join(dir, "dep"))
    if not dep then return nil, "missing depfile" end
    if #dep ~= meta["depfile-size"] then return nil, "depfile size" end
    if fast.hash(dep) ~= meta["depfile-fast"] then return nil, "corrupt depfile" end
  end
  return meta
end

--- True when an entry directory exists for this identity. Cheap: it does not
-- validate the entry (lookup does).
function ObjCache:has(identity)
  return self.enabled and util.is_dir(self:entry_dir(identity))
end

--- Replace an invalid entry at `dir` with nothing, safely: the directory is
-- renamed aside first, then validated again. If a concurrent writer published
-- a good entry in between, it is renamed back and never deleted.
function ObjCache:_discard_invalid(dir, identity, want_dep)
  local victim = dir .. ".bad." .. tostring({}):match("0x(%x+)")
    .. "." .. tostring(math.random(1000000))
  if not os.rename(dir, victim) then return false end
  local meta = valid_entry(self, victim, identity, want_dep and "dep" or nil)
  if meta then
    if not os.rename(victim, dir) then
      -- could not restore the path: never delete a good entry, keep it aside
      return false
    end
    return false
  end
  util.remove_all(victim, self.root)
  return true
end

--- Look up an entry. Returns meta on a valid hit, nil, reason otherwise.
-- Rejected entries are left in place (a stale reader must never delete a good
-- entry published by a concurrent writer); store() replaces them.
function ObjCache:lookup(identity, want_dep)
  if not self.enabled then return nil, "disabled" end
  local dir = self:entry_dir(identity)
  if not util.is_dir(dir) then
    self.stats.misses = self.stats.misses + 1
    return nil, "miss"
  end
  local meta, reason = valid_entry(self, dir, identity, want_dep and "dep" or nil)
  if not meta then
    self.stats.misses = self.stats.misses + 1
    self.stats.rejected = self.stats.rejected + 1
    return nil, reason
  end
  self.stats.hits = self.stats.hits + 1
  self.stats.hits_bytes = self.stats.hits_bytes + (meta["artifact-size"] or 0)
  if not self.readonly then self:touch(dir, meta) end
  return meta
end

--- Update the access time at most once a minute (LRU input, not semantics).
function ObjCache:touch(dir, meta)
  local now = os.time()
  if now - (meta.accessed or 0) < 60 then return end
  meta.accessed = now
  util.write_file_atomic(util.join(dir, "meta"), encode_meta(meta))
end

--- Copy the cached object (and depfile) to their real paths.
function ObjCache:restore(identity, obj_path, dep_path)
  local meta = self:lookup(identity, dep_path ~= nil)
  if not meta then return false end
  local dir = self:entry_dir(identity)
  local data = util.read_file(util.join(dir, "data"))
  if not data then return false end
  util.write_file_atomic(obj_path, data)
  if dep_path then
    local dep = util.read_file(util.join(dir, "dep"))
    if not dep then return false end
    util.write_file_atomic(dep_path, dep)
  end
  self.stats.bytes = self.stats.bytes + #data
  return true
end

--- Publish an artifact. info is an optional table of descriptive fields.
function ObjCache:store(identity, obj_path, dep_path, info)
  if not self.enabled or self.readonly then return false end
  local data = util.read_file(obj_path)
  if not data then return false end
  local dep = dep_path and util.read_file(dep_path) or nil
  local final = self:entry_dir(identity)
  if util.is_dir(final) then
    if valid_entry(self, final, identity, dep and "dep" or nil) then
      -- an existing valid entry wins: entries are immutable once published
      return false
    end
    -- a corrupt or incomplete entry: replace it, never delete a good one
    if not self:_discard_invalid(final, identity, dep ~= nil) then return false end
  end
  local tmp = util.join(self.root, FORMAT .. "/tmp",
    tostring(os.time()) .. "-" .. tostring({}):match("0x(%x+)")
    .. "-" .. tostring(math.random(1000000)))
  local tmp_root = util.join(self.root, FORMAT .. "/tmp")
  local function publish()
    util.mkdir_p(tmp)
    util.write_file(util.join(tmp, "data"), data)
    if dep then util.write_file(util.join(tmp, "dep"), dep) end
    local meta = {
      version = 1,
      identity = identity,
      ["artifact-size"] = #data,
      ["artifact-fast"] = fast.hash(data),
      ["artifact-sha256"] = sha256.sha256(data),
      ["depfile-size"] = dep and #dep or 0,
      ["depfile-fast"] = dep and fast.hash(dep) or "",
      created = os.time(),
      accessed = os.time(),
    }
    for k, v in pairs(info or {}) do
      if type(v) == "string" or type(v) == "number" then meta[k] = v end
    end
    util.write_file(util.join(tmp, "meta"), encode_meta(meta))
    util.mkdir_p(util.dirname(final))
    local renamed = os.rename(tmp, final)
    if not renamed then
      -- another writer published first (or the filesystem refused): the
      -- existing entry is authoritative, discard ours
      util.remove_all(tmp, tmp_root)
      return false
    end
    self.stats.stores = self.stats.stores + 1
    return true
  end
  local ok, published = pcall(publish)
  if not ok then
    pcall(util.remove_all, tmp, tmp_root)
    return false
  end
  return published
end

-- ---------------------------------------------------------------------------
-- maintenance
-- ---------------------------------------------------------------------------

--- All entries as { identity, dir, size, accessed }.
function ObjCache:entries()
  local out = {}
  local root = self:objects_dir()
  -- collect unique entry directories from their meta files
  local seen = {}
  for _, file in ipairs(util.list_files(root)) do
    if util.basename(file) == "meta" then
      local dir = util.dirname(file)
      if not seen[dir] then
        seen[dir] = true
        local meta = self:read_meta(dir) or {}
        local size = (tonumber(meta["artifact-size"]) or 0) + (tonumber(meta["depfile-size"]) or 0)
        out[#out + 1] = { identity = meta.identity, dir = dir, size = size,
          accessed = tonumber(meta.accessed) or 0, created = tonumber(meta.created) or 0,
          meta = meta }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.accessed ~= b.accessed then return a.accessed < b.accessed end
    return (a.identity or "") < (b.identity or "")
  end)
  return out
end

--- Total bytes currently stored.
function ObjCache:size()
  local total = 0
  for _, entry in ipairs(self:entries()) do total = total + entry.size end
  return total
end

--- Remove oldest entries until the cache fits in the budget. Returns removed
-- count and freed bytes.
function ObjCache:enforce_budget()
  if self.budget <= 0 or self.readonly or not self.enabled then return 0, 0 end
  local entries = self:entries()
  local total = 0
  for _, entry in ipairs(entries) do total = total + entry.size end
  local removed, freed = 0, 0
  local index = 1
  while total > self.budget and index <= #entries do
    local entry = entries[index]
    util.remove_all(entry.dir, self.root)
    total = total - entry.size
    freed = freed + entry.size
    removed = removed + 1
    index = index + 1
  end
  return removed, freed
end

--- Remove every entry (or the whole cache with `all`).
function ObjCache:clean(all)
  if self.readonly then return 0 end
  local removed = 0
  if all then
    util.remove_all(util.join(self.root, FORMAT), self.root)
    return 1
  end
  for _, entry in ipairs(self:entries()) do
    util.remove_all(entry.dir, self.root)
    removed = removed + 1
  end
  util.remove_all(util.join(self.root, FORMAT .. "/tmp"), self.root)
  util.remove_all(util.join(self.root, FORMAT .. "/index"), self.root)
  return removed
end

--- Verify every entry: identity recomputation is impossible without the
-- original inputs, so this checks stored digests and reports corruption.
function ObjCache:verify_all()
  local ok_count, bad = 0, {}
  for _, entry in ipairs(self:entries()) do
    local meta, reason = valid_entry(self, entry.dir, entry.identity, nil)
    if not meta then
      bad[#bad + 1] = { identity = entry.identity, reason = reason }
    else
      ok_count = ok_count + 1
    end
  end
  return ok_count, bad
end

function ObjCache:report()
  local s = self.stats
  return string.format("objcache: %d hit(s), %d miss(es), %d store(s), %d rejected, %d byte(s) reused",
    s.hits, s.misses, s.stores, s.rejected, s.hits_bytes)
end

M.ObjCache = ObjCache
M.FORMAT = FORMAT

return M
