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

local function portable_hash(s, mul)
  -- Kept below 2^32 so every product stays exact in doubles: identical on
  -- Lua 5.1, LuaJIT and 5.4.
  local h = 5381
  for i = 1, #s do
    h = (h * mul + s:byte(i)) % 4294967296
  end
  return h
end

function M.hash(parts)
  local data = table.concat(parts, "\0")
  return string.format("%08x%08x", portable_hash(data, 131), portable_hash(data, 257))
end

-- Signature of the whole runtime: the C sources (in a fixed order), the
-- public header and the pattern header.
function M.runtime(runtime, sources)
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
  return M.hash({
    readfile(runtime .. "/luanc_rt.h") or "",
    readfile(runtime .. "/luanc_pattern.h") or "",
  })
end

return M
