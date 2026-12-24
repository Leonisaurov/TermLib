-- Lua 5.4 lexer, written in portable Lua (5.1 .. 5.5 host).
--
-- The lexer follows the reference lexer (llex.c) closely:
--   * numerals are consumed with the same state machine, so "1..2" is a
--     malformed number exactly like in the reference implementation;
--   * long brackets ([==[ ... ]==]) work for strings and comments;
--   * every escape supported by Lua 5.4 is decoded (\z, \xXX, \ddd,
--     \u{XXX}, escaped newlines);
--   * newline sequences (\n, \r, \n\r, \r\n) count as one line.
--
-- Numeric literals keep their *text*; the compiler never needs a 64-bit
-- integer host type.  `value` is a double approximation used only for
-- analysis and safe constant folding.  The C backend emits the original
-- text (see docs/decisions.md, D-004).

local diagnostics = require("luanc.frontend.diagnostics")

local M = {}

M.KEYWORDS = {
  ["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true,
  ["elseif"] = true, ["end"] = true, ["false"] = true, ["for"] = true,
  ["function"] = true, ["goto"] = true, ["if"] = true, ["in"] = true,
  ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
  ["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
  ["until"] = true, ["while"] = true,
}

local SYMBOLS3 = { ["..."] = true }
local SYMBOLS2 = {
  [".."] = true, ["::"] = true, ["<<"] = true, [">>"] = true, ["//"] = true,
  ["=="] = true, ["~="] = true, ["<="] = true, [">="] = true,
}
local SYMBOLS1 = {}
for c in ("+-*/%^#&~|<>=(){}[];:,."):gmatch(".") do SYMBOLS1[c] = true end

-- Byte classification tables: one table lookup replaces several numeric
-- comparisons and a function call in the hot scan loops.
local DIGIT_B, HEX_B, ALPHA_B, ALNUM_B, SPACE_B, NEWLINE_B, CHARS = {}, {}, {}, {}, {}, {}, {}
for b = 0, 255 do
  local digit = b >= 48 and b <= 57
  local alpha = (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or b == 95
  DIGIT_B[b] = digit
  HEX_B[b] = digit or (b >= 97 and b <= 102) or (b >= 65 and b <= 70)
  ALPHA_B[b] = alpha
  ALNUM_B[b] = alpha or digit
  SPACE_B[b] = b == 32 or b == 9 or b == 11 or b == 12
  NEWLINE_B[b] = b == 10 or b == 13
  CHARS[b] = string.char(b)
end
local function is_digit(b) return DIGIT_B[b] end
local function is_hexdigit(b) return HEX_B[b] end
local function is_alpha(b) return ALPHA_B[b] end
local function is_alnum(b) return ALNUM_B[b] end
local function is_space(b) return SPACE_B[b] end
local function is_newline(b) return NEWLINE_B[b] end
local byte = string.byte
local sub = string.sub
local SYMBOLS1_B = {}
for b = 0, 255 do
  local c = CHARS[b]
  if SYMBOLS1[c] then SYMBOLS1_B[b] = c end
end
local SYMBOLS2_FIRST = {}
for sym in pairs(SYMBOLS2) do SYMBOLS2_FIRST[byte(sym, 1)] = true end
local ESCAPES = nil

-- How the reference shows a stray byte: printable symbols in quotes, any
-- other byte as '<\N>' (luaX_token2str).
local function symbol_error_text(c)
  local b = c:byte()
  if b and b >= 32 and b < 127 then return "'" .. c .. "'" end
  return "'<\\" .. tostring(b) .. ">'"
end

local function utf8_encode(x)
  if x < 0x80 then return string.char(x) end
  local out = {}
  local n
  if x < 0x800 then n = 2
  elseif x < 0x10000 then n = 3
  elseif x < 0x200000 then n = 4
  elseif x < 0x4000000 then n = 5
  else n = 6 end
  for _ = 1, n - 1 do
    out[#out + 1] = string.char(0x80 + x % 0x40)
    x = math.floor(x / 0x40)
  end
  local first = 0x100 - 2 ^ (8 - n)
  out[#out + 1] = string.char(first + x)
  local rev = {}
  for i = #out, 1, -1 do rev[#rev + 1] = out[i] end
  return table.concat(rev)
end

-- Validate and classify a numeral exactly as Lua 5.4 does.
-- Returns { kind = "int" | "float", text = <source text>, value = <double> }
-- or nil when the text is malformed.
local INT64_MAX_TEXT = "9223372036854775807"
local function decimal_fits_integer(digits)
  digits = digits:gsub("^0+", "")
  if digits == "" then return true end
  if #digits < #INT64_MAX_TEXT then return true end
  if #digits > #INT64_MAX_TEXT then return false end
  return digits <= INT64_MAX_TEXT
end

local function parse_number(text)
  local value
  if text:match("^0[xX]") then
    local body = text:sub(3)
    local mant, exp = body:match("^([%x%.]*)[pP]([%+%-]?%d*)$")
    if not mant then
      if body:find("[pP]") then return nil end
      mant, exp = body, "0"
    end
    if exp == "" or exp == "+" or exp == "-" then return nil end
    local intpart, fracpart = mant:match("^([%x]*)%.?([%x]*)$")
    if not intpart or #intpart + #fracpart == 0 then return nil end
    local v = 0.0 -- force float arithmetic: a 5.3+ host would wrap integers
    for i = 1, #intpart do
      v = v * 16 + tonumber(intpart:sub(i, i), 16)
    end
    local scale = 1 / 16
    for i = 1, #fracpart do
      v = v + tonumber(fracpart:sub(i, i), 16) * scale
      scale = scale / 16
    end
    local e = tonumber(exp) or 0
    if e ~= 0 then v = v * 2 ^ e end
    value = v
    local isint = not mant:find("%.") and not body:find("[pP]")
    return { kind = isint and "int" or "float", text = text, value = value }
  end
  local mant, exp = text:match("^([%d%.]*)([eE][%+%-]?%d*)$")
  if not mant then
    if text:find("[eE]") then return nil end
    mant, exp = text, ""
  end
  local intpart, fracpart = mant:match("^(%d*)%.?(%d*)$")
  if not intpart or #intpart + #fracpart == 0 then return nil end
  -- reject a second dot (the pattern above already anchors the whole text,
  -- so a second dot simply fails to match and is caught here)
  value = tonumber(text)
  if value == nil then return nil end
  value = value + 0.0 -- normalize to float on every host
  if exp ~= "" then
    local edigits = exp:gsub("^[eE][%+%-]?", "")
    if edigits == "" then return nil end
  end
  local isint = not mant:find("%.") and exp == "" and decimal_fits_integer(mant)
  return { kind = isint and "int" or "float", text = text, value = value }
end
M.parse_number = parse_number

local Lexer = {}
Lexer.__index = Lexer

function M.new(src, chunkname)
  return setmetatable({
    src = src,
    n = #src,
    pos = 1,
    line = 1,
    linestart = 1,
    chunkname = chunkname or "=(source)",
  }, Lexer)
end

function Lexer:error_at(line, col, msg)
  diagnostics.raise("syntax", self.chunkname, line, col, msg)
end

function Lexer:error_here(msg)
  self:error_at(self.line, self.pos - self.linestart + 1, msg)
end

function Lexer:peek_char(off)
  return self.src:sub(self.pos + (off or 0), self.pos + (off or 0))
end

function Lexer:consume_newline()
  local src, pos = self.src, self.pos
  local first = byte(src, pos) or 0
  pos = pos + 1
  local second = byte(src, pos) or 0
  if NEWLINE_B[second] and second ~= first then
    pos = pos + 1
  end
  self.pos = pos
  self.line = self.line + 1
  self.linestart = pos
end

-- Level of a long bracket at the current position, or nil.
function Lexer:long_bracket_level()
  local src = self.src
  local p = self.pos + 1
  local level = 0
  while byte(src, p) == 61 do
    level = level + 1
    p = p + 1
  end
  if byte(src, p) == 91 then return level, p + 1 end
  return nil
end

function Lexer:read_long(level, after, startline, is_comment)
  self.pos = after
  -- A newline right after the opening bracket is skipped.
  if is_newline(string.byte(self.src:sub(self.pos, self.pos)) or 0) then
    self:consume_newline()
  end
  local out = {}
  while true do
    if self.pos > self.n then
      local what = is_comment and "long comment" or "long string"
      -- The reference reports at the line where EOF was reached.
      self:error_at(self.line, 1,
        "unfinished " .. what .. " (starting at line " .. startline .. ") near <eof>")
    end
    local b = string.byte(self.src, self.pos)
    if b == 93 then -- ']'
      local p = self.pos + 1
      local l = 0
      while p <= self.n and self.src:sub(p, p) == "=" do
        l = l + 1
        p = p + 1
      end
      if l == level and self.src:sub(p, p) == "]" then
        self.pos = p + 1
        return is_comment and nil or table.concat(out)
      end
      if not is_comment then out[#out + 1] = "]" end
      self.pos = self.pos + 1
    elseif is_newline(b) then
      self:consume_newline()
      if not is_comment then out[#out + 1] = "\n" end
    else
      if not is_comment then out[#out + 1] = self.src:sub(self.pos, self.pos) end
      self.pos = self.pos + 1
    end
  end
end

function Lexer:read_string(delim)
  local start = self.pos
  self.pos = self.pos + 1
  local out = {}
  local escapes = ESCAPES
  if not escapes then
    escapes = { a = "\a", b = "\b", f = "\f", n = "\n", r = "\r",
                t = "\t", v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'" }
    ESCAPES = escapes
  end
  -- The reference reports the token read so far: "'" .. text .. "'".  The
  -- exact stop is the last byte the lexer examined (it is part of the
  -- message even when it was not consumed).
  local function fail(msg, stop)
    local text = self.src:sub(start, stop or self.pos)
    -- The reference reports at the line reached so far, not the start.
    self:error_at(self.line, 1, msg .. " near '" .. text .. "'")
  end
  while true do
    if self.pos > self.n then
      self:error_at(self.line, 1, "unfinished string near <eof>")
    end
    local c = self.src:sub(self.pos, self.pos)
    if c == delim then
      self.pos = self.pos + 1
      return table.concat(out)
    elseif c == "\\" then
      self.pos = self.pos + 1
      local e = self.src:sub(self.pos, self.pos)
      if e == "" then
        self:error_at(self.line, 1, "unfinished string near <eof>")
      elseif escapes[e] then
        out[#out + 1] = escapes[e]
        self.pos = self.pos + 1
      elseif is_newline(string.byte(e)) then
        out[#out + 1] = "\n"
        self:consume_newline()
      elseif e == "x" then
        self.pos = self.pos + 1
        local h1, h2 = self.src:sub(self.pos, self.pos), self.src:sub(self.pos + 1, self.pos + 1)
        if not h1:match("%x") then fail("hexadecimal digit expected") end
        if not h2:match("%x") then fail("hexadecimal digit expected", self.pos + 1) end
        out[#out + 1] = string.char(tonumber(h1 .. h2, 16))
        self.pos = self.pos + 2
      elseif e == "z" then
        self.pos = self.pos + 1
        while true do
          local b = string.byte(self.src, self.pos) or 0
          if is_space(b) then
            self.pos = self.pos + 1
          elseif is_newline(b) then
            self:consume_newline()
          else
            break
          end
        end
      elseif e == "u" then
        self.pos = self.pos + 1
        if self.src:sub(self.pos, self.pos) ~= "{" then
          fail("missing '{'")
        end
        self.pos = self.pos + 1
        local hex = self.src:match("^(%x+)", self.pos) or ""
        if hex == "" then fail("hexadecimal digit expected") end
        self.pos = self.pos + #hex
        if self.src:sub(self.pos, self.pos) ~= "}" then
          fail("missing '}'")
        end
        self.pos = self.pos + 1
        -- Lua allows at most 8 hex digits; the value must fit 31 bits.
        local v = 0
        for i = 1, #hex do v = v * 16 + tonumber(hex:sub(i, i), 16) end
        if #hex > 8 or v > 0x7FFFFFFF then
          -- The reference's token text stops at the last hex digit.
          fail("UTF-8 value too large", self.pos - 2)
        end
        out[#out + 1] = utf8_encode(v)
      elseif is_digit(string.byte(e)) then
        local digits = self.src:match("^%d%d?%d?", self.pos)
        local v = tonumber(digits)
        if v > 255 then
          -- The reference's token text runs through the closing delimiter.
          local stop = self.pos + #digits
          if self.src:sub(stop, stop) ~= delim then stop = stop - 1 end
          fail("decimal escape too large", stop)
        end
        out[#out + 1] = string.char(v)
        self.pos = self.pos + #digits
      else
        fail("invalid escape sequence")
      end
    elseif is_newline(string.byte(c)) then
      -- literal newline inside a short string is an error in Lua
      fail("unfinished string", self.pos - 1)
    else
      out[#out + 1] = c
      self.pos = self.pos + 1
    end
  end
end

function Lexer:read_numeral()
  local startline = self.line
  local startcol = self.pos - self.linestart + 1
  local src, n, pos = self.src, self.n, self.pos
  local start = pos
  pos = pos + 1
  local expo1, expo2 = 101, 69 -- "eE"
  if byte(src, start) == 48 then
    local c = byte(src, pos)
    if c == 120 or c == 88 then -- "xX"
      pos = pos + 1
      expo1, expo2 = 112, 80 -- "pP"
    end
  end
  while pos <= n do
    local b = byte(src, pos)
    if b == expo1 or b == expo2 then
      pos = pos + 1
      local s = byte(src, pos)
      if s == 43 or s == 45 then pos = pos + 1 end
    elseif HEX_B[b] or b == 46 then
      pos = pos + 1
    else
      break
    end
  end
  -- A numeral touching a letter is malformed, and the letter is part of the
  -- token in the message (llex.c read_numeral).
  local nb = byte(src, pos)
  if nb and ALPHA_B[nb] then
    pos = pos + 1
  end
  self.pos = pos
  local text = sub(src, start, pos - 1)
  local parsed = parse_number(text)
  if not parsed then
    self:error_at(startline, startcol, "malformed number near '" .. text .. "'")
  end
  return parsed
end

function Lexer:skip_space_and_comments()
  local src, n = self.src, self.n
  local pos, line, linestart = self.pos, self.line, self.linestart
  while true do
    local b = byte(src, pos) or 0
    if SPACE_B[b] then
      pos = pos + 1
    elseif NEWLINE_B[b] then
      local first = b
      pos = pos + 1
      local b2 = byte(src, pos) or 0
      if NEWLINE_B[b2] and b2 ~= first then pos = pos + 1 end
      line = line + 1
      linestart = pos
    elseif b == 45 and byte(src, pos + 1) == 45 then
      pos = pos + 2
      local is_long = false
      if byte(src, pos) == 91 then
        local p = pos + 1
        local level = 0
        while byte(src, p) == 61 do
          level = level + 1
          p = p + 1
        end
        if byte(src, p) == 91 then
          self.pos, self.line, self.linestart = pos, line, linestart
          self:read_long(level, p + 1, line, true)
          pos, line, linestart = self.pos, self.line, self.linestart
          is_long = true
        end
      end
      if not is_long then
        while pos <= n do
          local c = byte(src, pos)
          if NEWLINE_B[c] then break end
          pos = pos + 1
        end
      end
    else
      break
    end
  end
  self.pos, self.line, self.linestart = pos, line, linestart
end

function Lexer:next()
  self:skip_space_and_comments()
  local src, n = self.src, self.n
  local pos = self.pos
  local line = self.line
  local col = pos - self.linestart + 1
  if pos > n then
    return { tag = "eof", line = line, col = col }
  end
  local b = byte(src, pos)
  if ALPHA_B[b] then
    local start = pos
    pos = pos + 1
    while pos <= n do
      local nb = byte(src, pos)
      if not ALNUM_B[nb] then break end
      pos = pos + 1
    end
    self.pos = pos
    local name = sub(src, start, pos - 1)
    local tag = M.KEYWORDS[name] and name or "name"
    return { tag = tag, value = name, line = line, col = col }
  elseif DIGIT_B[b] or (b == 46 and DIGIT_B[byte(src, pos + 1) or 0]) then
    local num = self:read_numeral()
    return { tag = "number", value = num, line = line, col = col }
  elseif b == 34 or b == 39 then -- quotes
    local value = self:read_string(CHARS[b])
    -- The raw source text (delimiters included), like the reference lexer
    -- buffer: syntax errors show it verbatim.
    return { tag = "string", value = value, raw = sub(src, pos, self.pos - 1),
             line = line, col = col }
  elseif b == 91 then -- '['
    self.pos = pos
    local level, after = self:long_bracket_level()
    if level then
      local value = self:read_long(level, after, line, false)
      return { tag = "string", value = value, raw = sub(src, pos, self.pos - 1),
               line = line, col = col, long = true }
    end
    self.pos = pos + 1
    return { tag = "[", line = line, col = col }
  else
    if b == 46 and byte(src, pos + 1) == 46 and byte(src, pos + 2) == 46 then
      self.pos = pos + 3
      return { tag = "...", line = line, col = col }
    end
    if SYMBOLS2_FIRST[b] then
      local two = sub(src, pos, pos + 1)
      if SYMBOLS2[two] then
        self.pos = pos + 2
        return { tag = two, line = line, col = col }
      end
    end
    local one = SYMBOLS1_B[b]
    if one then
      self.pos = pos + 1
      return { tag = one, line = line, col = col }
    end
    -- Any other byte is a single-byte token, like the reference lexer: the
    -- parser reports it (the message escapes non-printable ones).
    self.pos = pos + 1
    return { tag = CHARS[b] or string.char(b), line = line, col = col }
  end
end

-- Tokenize a whole chunk.  A leading '#' line (shebang) is skipped, like
-- luaL_loadfile does, unless opts.no_shebang: a chunk given to load() is not
-- a file and the '#' is a syntax error there.
function M.tokenize(src, chunkname, opts)
  if src:sub(1, 1) == "#" and not (opts and opts.no_shebang) then
    local nl = src:find("\r?\n")
    if nl then
      src = string.rep(" ", nl) .. src:sub(nl + 1)
    else
      src = ""
    end
  end
  local lx = M.new(src, chunkname)
  local tokens = {}
  while true do
    local tok = lx:next()
    tokens[#tokens + 1] = tok
    if tok.tag == "eof" then break end
  end
  return tokens
end

M.Lexer = Lexer
M.symbol_error_text = symbol_error_text

return M
