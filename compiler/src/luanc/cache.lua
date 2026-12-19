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

function M.fetch(key)
  local path = M.dir() .. "/" .. key .. ".bin"
  local f = io.open(path, "rb")
  if not f then return nil end
  f:close()
  return path
end

function M.store(key, artifact)
  local dir = M.dir()
  os.execute("mkdir -p " .. shquote(dir))
  local src = io.open(artifact, "rb")
  if not src then return nil end
  local data = src:read("*a")
  src:close()
  local path = dir .. "/" .. key .. ".bin"
  local dst = io.open(path, "wb")
  if not dst then return nil end
  dst:write(data)
  dst:close()
  return path
end

function M.restore(cached, output)
  if cached == output then return true end
  local src = io.open(cached, "rb")
  if not src then return false end
  local data = src:read("*a")
  src:close()
  local dst = io.open(output, "wb")
  if not dst then return false end
  dst:write(data)
  dst:close()
  os.execute("chmod +x " .. shquote(output))
  return true
end

return M
