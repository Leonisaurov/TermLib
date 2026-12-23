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

local function is_digit(b) return b >= 48 and b <= 57 end
local function is_hexdigit(b)
  return is_digit(b) or (b >= 97 and b <= 102) or (b >= 65 and b <= 70)
end
local function is_alpha(b)
  return (b >= 97 and b <= 122) or (b >= 65 and b <= 90) or b == 95
end
local function is_alnum(b) return is_alpha(b) or is_digit(b) end
local function is_space(b)
  return b == 32 or b == 9 or b == 11 or b == 12
end
local function is_newline(b) return b == 10 or b == 13 end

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
  local first = self.src:sub(self.pos, self.pos)
  self.pos = self.pos + 1
  local second = self.src:sub(self.pos, self.pos)
  if is_newline(string.byte(second) or 0) and second ~= first then
    self.pos = self.pos + 1
  end
  self.line = self.line + 1
  self.linestart = self.pos
end

-- Level of a long bracket at the current position, or nil.
function Lexer:long_bracket_level()
  local p = self.pos + 1
  local level = 0
  while self.src:sub(p, p) == "=" do
    level = level + 1
    p = p + 1
  end
  if self.src:sub(p, p) == "[" then return level, p + 1 end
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
  local escapes = { a = "\a", b = "\b", f = "\f", n = "\n", r = "\r",
                    t = "\t", v = "\v", ["\\"] = "\\", ['"'] = '"', ["'"] = "'" }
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
  local out = {}
  out[#out + 1] = self.src:sub(self.pos, self.pos)
  self.pos = self.pos + 1
  local expo = "eE"
  if out[1] == "0" then
    local c = self.src:sub(self.pos, self.pos)
    if c == "x" or c == "X" then
      out[#out + 1] = c
      self.pos = self.pos + 1
      expo = "pP"
    end
  end
  while self.pos <= self.n do
    local b = string.byte(self.src, self.pos)
    local c = self.src:sub(self.pos, self.pos)
    if c == expo:sub(1, 1) or c == expo:sub(2, 2) then
      out[#out + 1] = c
      self.pos = self.pos + 1
      local s = self.src:sub(self.pos, self.pos)
      if s == "+" or s == "-" then
        out[#out + 1] = s
        self.pos = self.pos + 1
      end
    elseif is_hexdigit(b) or c == "." then
      out[#out + 1] = c
      self.pos = self.pos + 1
    else
      break
    end
  end
  -- A numeral touching a letter is malformed, and the letter is part of the
  -- token in the message (llex.c read_numeral).
  local nb = string.byte(self.src, self.pos)
  if nb and is_alpha(nb) then
    out[#out + 1] = self.src:sub(self.pos, self.pos)
    self.pos = self.pos + 1
  end
  local text = table.concat(out)
  local parsed = parse_number(text)
  if not parsed then
    self:error_at(startline, startcol, "malformed number near '" .. text .. "'")
  end
  return parsed
end

function Lexer:skip_space_and_comments()
  while true do
    local b = string.byte(self.src, self.pos) or 0
    if is_space(b) then
      self.pos = self.pos + 1
    elseif is_newline(b) then
      self:consume_newline()
    elseif b == 45 and self.src:sub(self.pos + 1, self.pos + 1) == "-" then
      self.pos = self.pos + 2
      local is_long = false
      if self.src:sub(self.pos, self.pos) == "[" then
        local level, after = self:long_bracket_level()
        if level then
          local startline = self.line
          self:read_long(level, after, startline, true)
          is_long = true
        end
      end
      if not is_long then
        while self.pos <= self.n do
          local c = string.byte(self.src, self.pos)
          if is_newline(c) then break end
          self.pos = self.pos + 1
        end
      end
    else
      return
    end
  end
end

function Lexer:next()
  self:skip_space_and_comments()
  local line = self.line
  local col = self.pos - self.linestart + 1
  local pos = self.pos
  if self.pos > self.n then
    return { tag = "eof", line = line, col = col, pos = pos }
  end
  local b = string.byte(self.src, self.pos)
  local c = self.src:sub(self.pos, self.pos)
  if is_alpha(b) or c == "_" then
    local start = self.pos
    self.pos = self.pos + 1
    while self.pos <= self.n and is_alnum(string.byte(self.src, self.pos)) do
      self.pos = self.pos + 1
    end
    local name = self.src:sub(start, self.pos - 1)
    local tag = M.KEYWORDS[name] and name or "name"
    return { tag = tag, value = name, line = line, col = col, pos = pos }
  elseif is_digit(b) or (c == "." and is_digit(string.byte(self.src, self.pos + 1) or 0)) then
    local num = self:read_numeral()
    return { tag = "number", value = num, line = line, col = col, pos = pos }
  elseif c == '"' or c == "'" then
    local value = self:read_string(c)
    -- The raw source text (delimiters included), like the reference lexer
    -- buffer: syntax errors show it verbatim.
    return { tag = "string", value = value, raw = self.src:sub(pos, self.pos - 1),
             line = line, col = col, pos = pos }
  elseif c == "[" then
    local level, after = self:long_bracket_level()
    if level then
      local value = self:read_long(level, after, line, false)
      return { tag = "string", value = value, raw = self.src:sub(pos, self.pos - 1),
               line = line, col = col, pos = pos, long = true }
    end
    self.pos = self.pos + 1
    return { tag = "[", line = line, col = col, pos = pos }
  else
    local three = self.src:sub(self.pos, self.pos + 2)
    if SYMBOLS3[three] then
      self.pos = self.pos + 3
      return { tag = three, line = line, col = col, pos = pos }
    end
    local two = self.src:sub(self.pos, self.pos + 1)
    if SYMBOLS2[two] then
      self.pos = self.pos + 2
      return { tag = two, line = line, col = col, pos = pos }
    end
    if SYMBOLS1[c] then
      self.pos = self.pos + 1
      return { tag = c, line = line, col = col, pos = pos }
    end
    -- Any other byte is a single-byte token, like the reference lexer: the
    -- parser reports it (the message escapes non-printable ones).
    self.pos = self.pos + 1
    return { tag = c, line = line, col = col, pos = pos }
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
