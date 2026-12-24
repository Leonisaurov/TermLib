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
-- The four lanes are independent: one pass over the bytes computes all of
-- them (same values as four separate passes, fewer string:byte calls).
function M.digest128(s)
  s = tostring(s)
  local h1, h2, h3, h4 = LANES[1].offset, LANES[2].offset,
    LANES[3].offset, LANES[4].offset
  local p1, p2, p3, p4 = LANES[1].prime, LANES[2].prime,
    LANES[3].prime, LANES[4].prime
  if math.type then
    for i = 1, #s do
      local b = s:byte(i)
      h1 = (h1 * p1 + b) % 4294967296
      h2 = (h2 * p2 + b) % 4294967296
      h3 = (h3 * p3 + b) % 4294967296
      h4 = (h4 * p4 + b) % 4294967296
    end
  else
    for i = 1, #s do
      local b = s:byte(i)
      h1 = (mul32(h1, p1) + b) % 4294967296
      h2 = (mul32(h2, p2) + b) % 4294967296
      h3 = (mul32(h3, p3) + b) % 4294967296
      h4 = (mul32(h4, p4) + b) % 4294967296
    end
  end
  return string.format("%08x%08x%08x%08x", h1, h2, h3, h4)
end

--- Compute the 32-bit content hash and the 128-bit digest in one pass.
-- Keeping both in one read/pass removes the duplicate source hashing done by
-- content signatures and the object-cache identity.
function M.hashes(s)
  s = tostring(s)
  local h0 = 2166136261
  local h1, h2, h3, h4 = LANES[1].offset, LANES[2].offset,
    LANES[3].offset, LANES[4].offset
  local p0 = 16777619
  local p1, p2, p3, p4 = LANES[1].prime, LANES[2].prime,
    LANES[3].prime, LANES[4].prime
  if math.type then
    for i = 1, #s do
      local b = s:byte(i)
      h0 = (h0 * p0 + b) % 4294967296
      h1 = (h1 * p1 + b) % 4294967296
      h2 = (h2 * p2 + b) % 4294967296
      h3 = (h3 * p3 + b) % 4294967296
      h4 = (h4 * p4 + b) % 4294967296
    end
  else
    for i = 1, #s do
      local b = s:byte(i)
      h0 = (mul32(h0, p0) + b) % 4294967296
      h1 = (mul32(h1, p1) + b) % 4294967296
      h2 = (mul32(h2, p2) + b) % 4294967296
      h3 = (mul32(h3, p3) + b) % 4294967296
      h4 = (mul32(h4, p4) + b) % 4294967296
    end
  end
  return string.format("%08x", h0),
    string.format("%08x%08x%08x%08x", h1, h2, h3, h4)
end

local Cache = {}
Cache.__index = Cache

function M.new(path)
  local self = setmetatable({ path = path, data = {} }, Cache)
  local util = require("luamake.util")
  local data = util.read_file(path)
  if data then
    -- The cache is serialized data, never a script.
    local result = require("luamake.evaluator").load_data(data, "@" .. path)
    if result then self.data = result end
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
  util.write_file_atomic_if_changed(self.path, table.concat(out, "\n") .. "\n")
end

M.Cache = Cache

return M
