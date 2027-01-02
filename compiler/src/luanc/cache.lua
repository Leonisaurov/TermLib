-- Reproducible build cache (NC4).
--
-- The key is a hash of everything that can change the artifact: compiler
-- version, mode, optimization level, C compiler and flags, the runtime
-- sources, and every module source (names and bytes, including manifest
-- assets).  Same key -> same executable; a hit copies the cached artifact
-- to the requested output.  No timestamps or absolute paths enter the
-- key, so the cache is reproducible and shareable between machines.
--
-- This caches the whole artifact.  Per-module separate compilation and
-- incremental linking are the next step (documented in ROADMAP).
local M = {}
local profile = require("luanc.profile")
local MAX_CACHE_BYTES = 1073741824 -- 1 GiB; larger artifacts bypass the cache.
local MAX_CACHE_TEXT = "1073741824"
local COPY_CHUNK = 65536

local function portable_hash(s, mul)
  -- Kept below 2^32 so every product stays exact in doubles: the key must
  -- be identical on Lua 5.1, LuaJIT and 5.4 (which may use integers).
  local h = 5381
  for i = 1, #s do
    h = (h * mul + s:byte(i)) % 4294967296
  end
  return h
end

function M.key(parts)
  local buf = {}
  for _, p in ipairs(parts) do
    local s = tostring(p)
    buf[#buf + 1] = #s .. ":" .. s
  end
  local data = table.concat(buf, "|")
  return string.format("%x-%x-%d", portable_hash(data, 131), portable_hash(data, 257), #data)
end

function M.dir()
  local env = os.getenv("LUANC_CACHE")
  if env and env ~= "" then return env end
  local xdg = os.getenv("XDG_CACHE_HOME")
  if xdg and xdg ~= "" then return xdg .. "/luanc" end
  local home = os.getenv("HOME")
  if home and home ~= "" then return home .. "/.cache/luanc" end
  return (os.getenv("TMPDIR") or "/tmp") .. "/luanc-cache"
end

local function shquote(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end

-- Magic numbers of the artifacts we cache.  A cached file that does not
-- start like an object/executable is treated as a miss and left untouched:
-- a corrupt or legacy cache entry must never become a silently broken build.
local MAGICS = {
  object = {
    "\127ELF",                       -- ELF
    "\207\250\237\254", "\254\237\250\207",  -- Mach-O 64 LE/BE
    "\202\254\190\186",              -- Mach-O universal
    "\100\134", "\170\100",          -- COFF: x86-64, ARM64
    "\076\001",                      -- COFF: i386
  },
  exe = {
    "\127ELF", "\207\250\237\254", "\254\237\250\207", "\202\254\190\186", "MZ",
  },
}

local function magic_bytes_ok(head, kind)
  local patterns = MAGICS[kind]
  if not patterns then return true end
  for _, m in ipairs(patterns) do
    if head:sub(1, #m) == m then return true end
  end
  return false
end

local function magic_ok(path, kind)
  local f = io.open(path, "rb")
  if not f then return false end
  local head = f:read(8) or ""
  f:close()
  return magic_bytes_ok(head, kind)
end

local function nonce()
  return string.format("%d-%d-%d", os.time(),
    math.floor((os.clock() or 0) * 1000000), math.random(0, 2147483647))
end

local function sha256_file(path)
  local started = profile.enabled() and profile.now() or nil
  local function done(value)
    if started then profile.record("cache_sha256", profile.now() - started) end
    return value
  end
  for _, cmd in ipairs({"sha256sum -- " .. shquote(path),
                         "shasum -a 256 -- " .. shquote(path)}) do
    local p = io.popen(cmd .. " 2>/dev/null", "r")
    if p then
      local line = p:read("*l") or ""
      local ok, why, code = p:close()
      local digest = line:match("^([%da-fA-F]+)")
      if (ok == true or ok == 0 or code == 0) and digest and #digest == 64 then
        return done(digest:lower())
      end
    end
  end
  return done(nil)
end

local function size_of(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local size = f:seek("end")
  f:close()
  return size
end

local function valid_size(size)
  return type(size) == "number" and size >= 0 and size <= MAX_CACHE_BYTES and size % 1 == 0
end

local function read_meta(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  -- The entire v3 pointer is under 96 bytes.  Bound metadata reads so a
  -- malformed cache sidecar cannot force an unbounded allocation.
  local data = f:read(128) or ""
  local extra = f:read(1)
  f:close()
  if extra then return nil end
  local size, digest = data:match("^LNC%-CACHE%-3 (%d+) ([%da-f]+)\n$")
  if not size or #digest ~= 64 then return nil end
  if (#size > #MAX_CACHE_TEXT) or
     (#size == #MAX_CACHE_TEXT and size > MAX_CACHE_TEXT) or
     (#size > 1 and size:sub(1, 1) == "0") then return nil end
  local n = tonumber(size)
  if not valid_size(n) then return nil end
  return n, digest
end

local function command_succeeded(a, _, c)
  return a == true or a == 0 or c == 0
end

local function temp_name(path)
  -- Claim a private sibling directory atomically.  A random-looking name
  -- alone is not sufficient here: several CLI processes can start in the
  -- same clock tick and Lua's default PRNG seed is process-local.
  for _ = 1, 32 do
    local dir = path .. ".tmp." .. nonce()
    local a, b, c = os.execute("mkdir -m 700 -- " .. shquote(dir) .. " 2>/dev/null")
    if command_succeeded(a, b, c) then
      return dir .. "/data", dir
    end
  end
  return nil
end

local function remove_temp(path, dir)
  if path then os.remove(path) end
  if dir then os.remove(dir) end
end

local function write_closed(path, data)
  local f = io.open(path, "wb")
  if not f then return false end
  local ok = f:write(data)
  if ok then ok = f:flush() end
  local closed = f:close()
  return ok ~= nil and closed == true
end

-- Copy a cache artifact with fixed memory use. The destination is private
-- staging; callers publish it only after hashing the completed file.
local function copy_to_stage(source, stage, expected_size, kind)
  local started = profile.enabled() and profile.now() or nil
  local function done(value)
    if started then profile.record("cache_copy", profile.now() - started) end
    return value
  end
  if not valid_size(expected_size) then return done(false) end
  local src = io.open(source, "rb")
  if not src then return done(false) end
  local actual_size = src:seek("end")
  if actual_size ~= expected_size or not src:seek("set", 0) then
    src:close()
    return done(false)
  end
  local dst = io.open(stage, "wb")
  if not dst then src:close(); return done(false) end

  local total, ok, magic_checked = 0, true, kind == nil
  while ok and total < expected_size do
    local amount = math.min(COPY_CHUNK, expected_size - total)
    local chunk = src:read(amount)
    if not chunk or #chunk == 0 then
      ok = false
    else
      if not magic_checked then
        if not magic_bytes_ok(chunk:sub(1, 8), kind) then ok = false end
        magic_checked = true
      end
      if ok and not dst:write(chunk) then ok = false end
      if ok then total = total + #chunk end
    end
  end
  if ok and total == expected_size and src:read(1) then ok = false end
  if ok and not magic_checked then ok = false end
  if ok and not dst:flush() then ok = false end
  local dst_closed, src_closed = dst:close(), src:close()
  if not ok or total ~= expected_size or not dst_closed or not src_closed then
    os.remove(stage)
    return done(false)
  end
  return done(true)
end

function M.fetch(key, kind)
  if type(key) ~= "string" or not key:match("^[%w%-]+$") then return nil end
  local dir = M.dir()
  local pointer = dir .. "/" .. key .. ".v3.ref"
  local expected_size, expected_sha = read_meta(pointer)
  if not expected_size then return nil end -- legacy or incomplete entry: miss, leave it intact
  local path = dir .. "/" .. key .. ".v3." .. expected_sha .. ".bin"
  if size_of(path) ~= expected_size or not magic_ok(path, kind) then return nil end
  local actual_sha = sha256_file(path)
  if not actual_sha or actual_sha ~= expected_sha then return nil end
  return path
end

-- Return the path named by a well-formed pointer without hashing the blob.
-- Callers must pass this candidate to restore before using it.  Keeping this
-- split lets restore hash the single staged file that will actually be
-- published, while still checking the pointer again after the candidate was
-- selected.
function M.lookup(key)
  if type(key) ~= "string" or not key:match("^[%w%-]+$") then return nil end
  local dir = M.dir()
  local expected_size, expected_sha = read_meta(dir .. "/" .. key .. ".v3.ref")
  if not expected_size then return nil end
  return dir .. "/" .. key .. ".v3." .. expected_sha .. ".bin"
end

function M.store(key, artifact)
  if type(key) ~= "string" or not key:match("^[%w%-]+$") then return nil end
  local dir = M.dir()
  os.execute("mkdir -p " .. shquote(dir))
  local artifact_size = size_of(artifact)
  if not valid_size(artifact_size) then return nil end
  local pointer = dir .. "/" .. key .. ".v3.ref"
  local blob_tmp, blob_dir = temp_name(pointer .. ".blob")
  if not blob_tmp then return nil end
  local written = copy_to_stage(artifact, blob_tmp, artifact_size)
  local digest = written and sha256_file(blob_tmp) or nil
  if not digest then
    remove_temp(blob_tmp, blob_dir)
    return nil
  end
  local path = dir .. "/" .. key .. ".v3." .. digest .. ".bin"
  if not os.rename(blob_tmp, path) then
    remove_temp(blob_tmp, blob_dir)
    return nil
  end
  os.remove(blob_dir)

  -- The artifact is immutable and digest-named before the single atomic
  -- pointer replacement. Concurrent readers see either a complete old
  -- entry or a complete new one; an interrupted writer leaves the old
  -- pointer untouched (at worst it leaves an unreferenced blob).
  local meta_tmp, meta_dir = temp_name(pointer)
  if not meta_tmp then return nil end
  local meta = string.format("LNC-CACHE-3 %d %s\n", artifact_size, digest)
  if not write_closed(meta_tmp, meta) then
    remove_temp(meta_tmp, meta_dir)
    return nil
  end
  if not os.rename(meta_tmp, pointer) then
    remove_temp(meta_tmp, meta_dir)
    return nil
  end
  os.remove(meta_dir)
  return path
end

function M.restore(cached, output, executable)
  if type(cached) ~= "string" or type(output) ~= "string" then return false end
  local dir, key, cached_sha = cached:match("^(.*)/([^/]+)%.v3%.([%da-f]+)%.bin$")
  if not dir or not key then return false end
  local expected_size, expected_sha = read_meta(dir .. "/" .. key .. ".v3.ref")
  if not expected_size or expected_sha ~= cached_sha then return false end
  local kind = executable and "exe" or "object"
  local out_tmp, out_dir = temp_name(output)
  if not out_tmp then return false end
  -- Stream into the single output staging file with fixed memory use, then
  -- hash exactly the closed bytes that are eligible for publication.
  if not copy_to_stage(cached, out_tmp, expected_size, kind) then
    remove_temp(out_tmp, out_dir)
    return false
  end
  if sha256_file(out_tmp) ~= expected_sha then
    remove_temp(out_tmp, out_dir)
    return false
  end
  if executable then
    local chmod_ok, chmod_why, chmod_code = os.execute("chmod +x " .. shquote(out_tmp))
    if not command_succeeded(chmod_ok, chmod_why, chmod_code) then
      remove_temp(out_tmp, out_dir)
      return false
    end
  end
  -- Reject pointer changes observed while the staged bytes were checked.
  -- The final read is immediately before publication; the rename itself
  -- cannot be conditional on the pointer remaining unchanged.
  local current_size, current_sha = read_meta(dir .. "/" .. key .. ".v3.ref")
  if current_size ~= expected_size or current_sha ~= expected_sha then
    remove_temp(out_tmp, out_dir)
    return false
  end
  local ok = os.rename(out_tmp, output)
  if not ok then remove_temp(out_tmp, out_dir); return false end
  os.remove(out_dir)
  return true
end

return M
