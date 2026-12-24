-- Content identity of the C runtime sources.
--
-- One value derived from every runtime source and header: a change to any
-- of them changes it.  It is used in three places that must agree:
--   * the per-object cache key (build.lua),
--   * the compiled runtime itself, as LNC_RUNTIME_SIG (a host knows which
--     runtime it carries),
--   * every Native Dynamic module, exported as lnc_dynruntime().
-- A module built from a different runtime than the host is therefore
-- rejected instead of corrupting the host's state.
local M = {}

-- The runtime C sources (the header files are added by M.runtime).
M.SOURCES = { "luanc_rt.c", "luanc_lib.c", "luanc_co.c", "luanc_pattern.c" }

local function readfile(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

local function portable_hash_pair(s)
  -- Both polynomial hashes over 32-bit big-endian words in one pass.  The
  -- previous per-byte loop dominated every dynamic compile (the runtime
  -- sources are ~368 KB); grouping four bytes keeps every product below
  -- 2^53 so Lua 5.1, LuaJIT and 5.4 produce the same signature.
  local M = 4294967296
  local byte = string.byte
  local h1, h2 = 5381, 5381
  local n, i = #s, 1
  while i + 3 <= n do
    local b1, b2, b3, b4 = byte(s, i, i + 3)
    local w = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
    h1 = (h1 * 131 + w) % M
    h2 = (h2 * 257 + w) % M
    i = i + 4
  end
  while i <= n do
    local b = byte(s, i)
    h1 = (h1 * 131 + b) % M
    h2 = (h2 * 257 + b) % M
    i = i + 1
  end
  return h1, h2
end

function M.hash(parts)
  local data = table.concat(parts, "\0")
  local h1, h2 = portable_hash_pair(data)
  return string.format("%08x%08x", h1, h2)
end

-- A LuaNC executable carries the C helper above (reachable through the
-- registry); an interpreted compiler uses the Lua implementation below.
local fast_hash
do
  local d = (rawget and rawget(_G, "debug")) or _G.debug
  if type(d) == "table" and type(d.getregistry) == "function" then
    local ok, reg = pcall(d.getregistry)
    if ok and type(reg) == "table" and type(reg.__luanc_hash_parts) == "function" then
      fast_hash = reg.__luanc_hash_parts
    end
  end
end
local unpack_values = (table.unpack or unpack)

function M.runtime(runtime, sources)
  if fast_hash then
    local args = {}
    for _, name in ipairs(sources) do
      args[#args + 1] = name
      args[#args + 1] = runtime .. "/" .. name
    end
    args[#args + 1] = "luanc_rt.h"
    args[#args + 1] = runtime .. "/luanc_rt.h"
    args[#args + 1] = "luanc_pattern.h"
    args[#args + 1] = runtime .. "/luanc_pattern.h"
    return fast_hash(unpack_values(args, 1, #args))
  end
  local parts = {}
  for _, name in ipairs(sources) do
    parts[#parts + 1] = name .. "\0" .. (readfile(runtime .. "/" .. name) or "")
  end
  parts[#parts + 1] = "luanc_rt.h\0" .. (readfile(runtime .. "/luanc_rt.h") or "")
  parts[#parts + 1] = "luanc_pattern.h\0" .. (readfile(runtime .. "/luanc_pattern.h") or "")
  return M.hash(parts)
end

-- Signature of the headers only: module units include luanc_rt.h, so a
-- change to a runtime .c file does not invalidate them.
function M.header(runtime)
  if fast_hash then
    return fast_hash(nil, runtime .. "/luanc_rt.h",
                     nil, runtime .. "/luanc_pattern.h")
  end
  return M.hash({
    readfile(runtime .. "/luanc_rt.h") or "",
    readfile(runtime .. "/luanc_pattern.h") or "",
  })
end

return M
