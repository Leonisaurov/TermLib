-- luamake: build cache and content hashing (no external dependencies).

local M = {}

local function mul32(a, b)
  -- (a * b) mod 2^32 without exceeding double precision.
  local a_hi = math.floor(a / 65536)
  local a_lo = a % 65536
  return (a_hi * b % 65536 * 65536 + a_lo * b) % 4294967296
end

--- Stable 32-bit hash of a string (polynomial rolling hash mod 2^32).
function M.hash(s)
  local h = 2166136261
  s = tostring(s)
  if math.type then
    -- Lua 5.3+: h * 16777619 stays below 2^63, so integer arithmetic is
    -- exact. `%` (not a bitwise operator) keeps this file parseable by 5.1.
    for i = 1, #s do
      h = (h * 16777619 + s:byte(i)) % 4294967296
    end
  else
    for i = 1, #s do
      h = (mul32(h, 16777619) + s:byte(i)) % 4294967296
    end
  end
  return string.format("%08x", h)
end

-- Four independent 32-bit lanes: a 128-bit digest for identity material.
-- It is not cryptographic (use SHA-256 when that matters), but a collision
-- needs all four lanes to collide at once, unlike the single 32-bit hash.
local LANES = {
  { prime = 16777619, offset = 2166136261 },
  { prime = 2246822519, offset = 3735928559 },
  { prime = 3266489917, offset = 305419896 },
  { prime = 668265263, offset = 2712847316 },
}

--- 128-bit (4 x 32-bit lanes) rolling digest, 32 hex characters.
function M.digest128(s)
  s = tostring(s)
  local out = {}
  for lane_index, lane in ipairs(LANES) do
    local h = lane.offset
    if math.type then
      for i = 1, #s do
        h = (h * lane.prime + s:byte(i)) % 4294967296
      end
    else
      for i = 1, #s do
        h = (mul32(h, lane.prime) + s:byte(i)) % 4294967296
      end
    end
    out[lane_index] = string.format("%08x", h)
  end
  return table.concat(out)
end

local Cache = {}
Cache.__index = Cache

function M.new(path)
  local self = setmetatable({ path = path, data = {} }, Cache)
  local util = require("luamake.util")
  local data = util.read_file(path)
  if data then
    local chunk
    if loadstring then
      chunk = loadstring(data, "@" .. path)
    else
      chunk = load(data, "@" .. path, "t", {})
    end
    if chunk then
      local ok, result = pcall(chunk)
      if ok and type(result) == "table" then self.data = result end
    end
  end
  return self
end

function Cache:get(key)
  return self.data[key]
end

function Cache:set(key, value)
  self.data[key] = value
end

function Cache:save()
  local util = require("luamake.util")
  local keys = {}
  for k in pairs(self.data) do keys[#keys + 1] = k end
  table.sort(keys)
  local out = { "return {" }
  for _, k in ipairs(keys) do
    local v = self.data[k]
    out[#out + 1] = string.format("  [%q] = { sig = %q, outputs = {", k, tostring(v.sig))
    for _, o in ipairs(v.outputs or {}) do
      out[#out + 1] = string.format("    %q,", o)
    end
    out[#out + 1] = "  },"
    if v.hashes then
      out[#out + 1] = "    hashes = {"
      for _, h in ipairs(v.hashes) do out[#out + 1] = string.format("      %q,", h) end
      out[#out + 1] = "    },"
    end
    out[#out + 1] = "  },"
  end
  out[#out + 1] = "}"
  util.write_file_atomic(self.path, table.concat(out, "\n") .. "\n")
end

M.Cache = Cache

return M
