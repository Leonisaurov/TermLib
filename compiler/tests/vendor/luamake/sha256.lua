-- luamake: SHA-256 in pure Lua.
-- Uses the interpreter's bitwise operators when available (Lua 5.3+) and an
-- arithmetic fallback on 5.1/5.2/LuaJIT. Both paths are tested against the
-- standard test vectors.

local M = {}

local unpack = table.unpack or unpack

local K = {
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

local H0 = {
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
  0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
}

-- ---------------------------------------------------------------------------
-- primitives
-- ---------------------------------------------------------------------------

local AND16 = {}
for a = 0, 15 do
  AND16[a] = {}
  for b = 0, 15 do
    local x, y, res, bit = a, b, 0, 1
    for _ = 1, 4 do
      if x % 2 == 1 and y % 2 == 1 then res = res + bit end
      x = math.floor(x / 2)
      y = math.floor(y / 2)
      bit = bit * 2
    end
    AND16[a][b] = res
  end
end

local function and8(x, y)
  local xh, xl = math.floor(x / 16), x % 16
  local yh, yl = math.floor(y / 16), y % 16
  return AND16[xh][yh] * 16 + AND16[xl][yl]
end

local function band_arith(a, b)
  local res, mul = 0, 1
  for _ = 1, 4 do
    res = res + and8(a % 256, b % 256) * mul
    a = math.floor(a / 256)
    b = math.floor(b / 256)
    mul = mul * 256
  end
  return res
end

local function bxor_arith(a, b)
  return (a + b - 2 * band_arith(a, b)) % 4294967296
end

local function bnot_arith(a)
  return 4294967295 - a
end

local function ror_arith(a, n)
  local low = a % 2 ^ n
  return (math.floor(a / 2 ^ n) + low * 2 ^ (32 - n)) % 4294967296
end

local function add_arith(a, b)
  return (a + b) % 4294967296
end

local arithmetic = {
  band = band_arith, bxor = bxor_arith, bnot = bnot_arith,
  ror = ror_arith, add = add_arith,
}

-- Lua 5.1's load() only accepts a reader function, so use loadstring there.
local function load_chunk(chunk)
  if loadstring then return loadstring(chunk, "=sha256") end
  return load(chunk, "=sha256", "t", {})
end

local native_chunk = load_chunk([[
local function u32(x) if x < 0 then return x + 4294967296 end return x end
return {
  band = function(a, b) return u32(a & b) end,
  bxor = function(a, b) return u32(a ~ b) end,
  bnot = function(a) return u32(~a & 0xffffffff) end,
  ror = function(a, n) return u32((a >> n) | (a << (32 - n))) end,
  add = function(a, b) return u32((a + b) & 0xffffffff) end,
}
]])

local native = native_chunk and native_chunk() or nil
M.arithmetic_primitives = arithmetic
M.native_primitives = native

-- ---------------------------------------------------------------------------
-- compression
-- ---------------------------------------------------------------------------

local function make_sha(prims)
  local band, bxor, bnot, ror, add =
    prims.band, prims.bxor, prims.bnot, prims.ror, prims.add

  local w = {}

  local function process(block, state)
    for i = 1, 16 do
      local b1, b2, b3, b4 = block:byte((i - 1) * 4 + 1, i * 4)
      w[i] = ((b1 * 256 + b2) * 256 + b3) * 256 + b4
    end
    for i = 17, 64 do
      local x, y = w[i - 15], w[i - 2]
      local s0 = bxor(ror(x, 7), bxor(ror(x, 18), math.floor(x / 8)))
      local s1 = bxor(ror(y, 17), bxor(ror(y, 19), math.floor(y / 1024)))
      w[i] = add(add(add(w[i - 16], s0), w[i - 7]), s1)
    end

    local a, b, c, d = state[1], state[2], state[3], state[4]
    local e, f, g, h = state[5], state[6], state[7], state[8]

    for i = 1, 64 do
      local S1 = bxor(ror(e, 6), bxor(ror(e, 11), ror(e, 25)))
      local ch = bxor(band(e, f), band(bnot(e), g))
      local t1 = add(add(add(add(h, S1), ch), K[i]), w[i])
      local S0 = bxor(ror(a, 2), bxor(ror(a, 13), ror(a, 22)))
      local maj = bxor(band(a, b), bxor(band(a, c), band(b, c)))
      local t2 = add(S0, maj)
      h, g, f, e = g, f, e, add(d, t1)
      d, c, b, a = c, b, a, add(t1, t2)
    end

    state[1] = add(state[1], a)
    state[2] = add(state[2], b)
    state[3] = add(state[3], c)
    state[4] = add(state[4], d)
    state[5] = add(state[5], e)
    state[6] = add(state[6], f)
    state[7] = add(state[7], g)
    state[8] = add(state[8], h)
  end

  return function(data)
    local len = #data
    local bits = len * 8
    local bits_hi = math.floor(bits / 4294967296)
    local bits_lo = bits % 4294967296
    local zeros = (55 - len) % 64
    local message = data .. "\128" .. string.rep("\0", zeros) .. string.char(
      math.floor(bits_hi / 16777216) % 256,
      math.floor(bits_hi / 65536) % 256,
      math.floor(bits_hi / 256) % 256,
      bits_hi % 256,
      math.floor(bits_lo / 16777216) % 256,
      math.floor(bits_lo / 65536) % 256,
      math.floor(bits_lo / 256) % 256,
      bits_lo % 256)

    local state = {}
    for i = 1, 8 do state[i] = H0[i] end
    for i = 1, #message, 64 do
      process(message:sub(i, i + 63), state)
    end

    local out = {}
    for i = 1, 8 do
      out[i] = string.format("%08x", state[i])
    end
    return table.concat(out)
  end
end

M._make = make_sha

--- SHA-256 hex digest of a string.
M.sha256 = make_sha(native or arithmetic)

--- SHA-256 of a file's contents.
function M.sha256_file(path)
  local f, err = io.open(path, "rb")
  if not f then error("cannot read " .. path .. ": " .. tostring(err), 0) end
  local data = f:read("*a")
  f:close()
  return M.sha256(data)
end

local function xor_byte(a, b)
  -- Portable byte XOR (no bitwise operators on Lua 5.1/LuaJIT).
  local res, bit = 0, 1
  for _ = 1, 8 do
    if a % 2 ~= b % 2 then res = res + bit end
    a, b, bit = math.floor(a / 2), math.floor(b / 2), bit * 2
  end
  return res
end

local function xor_bytes(a, b)
  local out = {}
  for i = 1, #a do
    out[i] = string.char(xor_byte(a:byte(i), b:byte(i)))
  end
  return table.concat(out)
end

--- HMAC-SHA256 (RFC 2104), hex digest. Keyed authentication for the optional
-- remote cache: a shared secret, so both sides must hold it.
function M.hmac_sha256(key, message)
  local block = 64
  if #key > block then key = M.sha256(key) end
  key = key .. string.rep("\0", block - #key)
  local ipad = string.rep(string.char(0x36), block)
  local opad = string.rep(string.char(0x5c), block)
  local inner = M.sha256(xor_bytes(key, ipad) .. message)
  -- sha256 returns hex; HMAC needs the inner digest bytes.
  local raw = inner:gsub("%x%x", function(hex) return string.char(tonumber(hex, 16)) end)
  return M.sha256(xor_bytes(key, opad) .. raw)
end

--- Best-effort constant-time comparison of two strings.
-- Pure Lua cannot guarantee constant time (the VM and the allocator are
-- outside our control), but this never returns at the first difference: it
-- walks every byte of both operands and accumulates the result. Used for the
-- HMAC tags of the remote cache, whose comparison is otherwise an early-exit
-- string equality.
function M.secure_equals(a, b)
  if type(a) ~= "string" or type(b) ~= "string" then return false end
  local len = #a > #b and #a or #b
  local diff = #a == #b and 0 or 1
  for i = 1, len do
    local x, y = a:byte(i) or 0, b:byte(i) or 0
    diff = diff + (x == y and 0 or 1)
  end
  return diff == 0
end

return M
