-- TermLib: small UTF-8 codec.
-- Implemented in plain Lua so the library runs identically on Lua 5.1-5.5,
-- LuaJIT and Fengari, without depending on the built-in utf8 library.

local M = {}

--- Decode one codepoint of string s starting at byte index i (1-based).
-- Returns codepoint, next byte index; or nil, i + 1 for an invalid byte.
function M.decode(s, i)
  i = i or 1
  local b = s:byte(i)
  if not b then return nil, i end
  if b < 0x80 then return b, i + 1 end

  local n, cp
  if b >= 0xC2 and b <= 0xDF then
    n, cp = 1, b - 0xC0
  elseif b >= 0xE0 and b <= 0xEF then
    n, cp = 2, b - 0xE0
  elseif b >= 0xF0 and b <= 0xF4 then
    n, cp = 3, b - 0xF0
  else
    return nil, i + 1
  end

  for k = 1, n do
    local c = s:byte(i + k)
    if not c or c < 0x80 or c > 0xBF then return nil, i + 1 end
    cp = cp * 64 + (c - 0x80)
  end

  -- Reject overlong encodings, UTF-16 surrogates and out-of-range values.
  if (n == 2 and cp < 0x800) or (n == 3 and cp < 0x10000)
     or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF) then
    return nil, i + 1
  end
  return cp, i + n + 1
end

--- Encode a codepoint as a UTF-8 string.
function M.encode(cp)
  if cp < 0x80 then
    return string.char(cp)
  elseif cp < 0x800 then
    return string.char(0xC0 + math.floor(cp / 0x40), 0x80 + cp % 0x40)
  elseif cp < 0x10000 then
    return string.char(
      0xE0 + math.floor(cp / 0x1000),
      0x80 + math.floor(cp / 0x40) % 0x40,
      0x80 + cp % 0x40)
  elseif cp <= 0x10FFFF then
    return string.char(
      0xF0 + math.floor(cp / 0x40000),
      0x80 + math.floor(cp / 0x1000) % 0x40,
      0x80 + math.floor(cp / 0x40) % 0x40,
      0x80 + cp % 0x40)
  end
  error("termlib.utf8: codepoint out of range: " .. tostring(cp))
end

--- Number of codepoints in s (invalid bytes count as one each).
function M.len(s)
  local n, i = 0, 1
  while i <= #s do
    local _, next_i = M.decode(s, i)
    i = next_i
    n = n + 1
  end
  return n
end

--- Iterate codepoints: for ch, cp, pos in utf8.chars(s) do ... end
-- ch is the raw substring of the codepoint (or of the invalid byte).
function M.chars(s)
  local i = 1
  return function()
    if i > #s then return nil end
    local cp, next_i = M.decode(s, i)
    local ch = s:sub(i, next_i - 1)
    local pos = i
    i = next_i
    return ch, cp or -1, pos
  end
end

--- Codepoint of the first character of s.
function M.codepoint(s, i)
  local cp = M.decode(s, i or 1)
  return cp
end

--- Codepoint-based substring (1-based, inclusive).
function M.sub(s, from, to)
  from = from or 1
  local out, n = {}, 0
  for ch in M.chars(s) do
    n = n + 1
    if n >= from and (not to or n <= to) then out[#out + 1] = ch end
    if to and n >= to then break end
  end
  return table.concat(out)
end

--- Truncate to at most n codepoints.
function M.truncate(s, n)
  if n <= 0 then return "" end
  return M.sub(s, 1, n)
end

return M
