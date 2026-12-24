-- TermLib: text styles and colors.
-- A Style holds attributes plus a foreground and background color.
-- style.sgr(style) returns the SGR parameter string used by the renderer.

local M = {}

local ATTR_ORDER = {
  "bold", "dim", "italic", "underline", "blink", "reverse", "hidden", "strikethrough",
}
local ATTR_CODE = {
  bold = 1, dim = 2, italic = 3, underline = 4, blink = 5,
  reverse = 7, hidden = 8, strikethrough = 9,
}
local BASE_COLORS = {
  black = 0, red = 1, green = 2, yellow = 3,
  blue = 4, magenta = 5, cyan = 6, white = 7,
}

local Style = {}
Style.__index = Style

local parse_cache = {}

local function color_code(v, bg)
  if type(v) == "number" then
    if v >= 0 and v <= 255 then
      return (bg and "48;5;" or "38;5;") .. v
    end
  elseif type(v) == "table" then
    if v[1] and v[2] and v[3] then
      return (bg and "48;2;" or "38;2;") .. v[1] .. ";" .. v[2] .. ";" .. v[3]
    end
  elseif type(v) == "string" then
    local hex = v:match("^#(%x%x%x%x%x%x)$")
    if hex then
      local r = tonumber(hex:sub(1, 2), 16)
      local g = tonumber(hex:sub(3, 4), 16)
      local b = tonumber(hex:sub(5, 6), 16)
      return (bg and "48;2;" or "38;2;") .. r .. ";" .. g .. ";" .. b
    end
    local n = tonumber(v)
    if n then return color_code(n, bg) end
    local bright = false
    local name = v
    if name:sub(1, 7) == "bright_" then
      bright = true
      name = name:sub(8)
    end
    local idx = BASE_COLORS[name]
    if idx then
      if bg then return tostring((bright and 100 or 40) + idx) end
      return tostring((bright and 90 or 30) + idx)
    end
  end
  error("termlib.style: invalid color: " .. tostring(v), 3)
end

local function split_tokens(spec)
  local out = {}
  for tok in spec:gmatch("[^%s,]+") do out[#out + 1] = tok end
  return out
end

--- Parse a style specification such as:
--   "bold red", "bold fg:#ff8800 bg:blue", "underline on 236", "italic #00ffff"
function M.parse(spec)
  local cached = parse_cache[spec]
  if cached then return cached end
  local st = setmetatable({}, Style)
  local toks = split_tokens(spec)
  local i = 1
  while i <= #toks do
    local tok = toks[i]
    local lower = tok:lower()
    if ATTR_CODE[lower] then
      st[lower] = true
    elseif lower == "on" then
      i = i + 1
      st.bg = toks[i]
    elseif lower:sub(1, 3) == "fg:" then
      st.fg = lower:sub(4)
    elseif lower:sub(1, 3) == "bg:" then
      st.bg = lower:sub(4)
    elseif lower:match("^#%x+$") or lower:match("^%d+$")
           or BASE_COLORS[lower] or lower:sub(1, 7) == "bright_" then
      st.fg = lower
    else
      error("termlib.style: unknown style token '" .. tok .. "'")
    end
    i = i + 1
  end
  parse_cache[spec] = st
  return st
end

--- Construct a Style from a spec string, a table of attributes or another Style.
function M.new(spec)
  if spec == nil then return setmetatable({}, Style) end
  if type(spec) == "string" then return M.parse(spec) end
  if type(spec) == "table" then
    if getmetatable(spec) == Style then return spec end
    local st = setmetatable({}, Style)
    for k, v in pairs(spec) do
      if k == "fg" or k == "bg" or ATTR_CODE[k] then st[k] = v end
    end
    return st
  end
  error("termlib.style: cannot build a style from " .. type(spec))
end

--- SGR parameter string for this style ("" for the default style).
function Style:sgr()
  if self._sgr then return self._sgr end
  local parts = {}
  for _, name in ipairs(ATTR_ORDER) do
    if self[name] then parts[#parts + 1] = tostring(ATTR_CODE[name]) end
  end
  if self.fg ~= nil then parts[#parts + 1] = color_code(self.fg, false) end
  if self.bg ~= nil then parts[#parts + 1] = color_code(self.bg, true) end
  self._sgr = table.concat(parts, ";")
  return self._sgr
end

--- Merge: attributes of other override this style.
function Style:merge(other)
  other = M.new(other)
  local out = setmetatable({}, Style)
  for _, name in ipairs(ATTR_ORDER) do
    out[name] = other[name] ~= nil and other[name] or self[name]
  end
  out.fg = other.fg ~= nil and other.fg or self.fg
  out.bg = other.bg ~= nil and other.bg or self.bg
  return out
end

--- True when the style carries no attribute or color.
function Style:is_default()
  return self:sgr() == ""
end

--- Accept nil, a Style, a spec string or a raw SGR parameter string.
-- Returns the SGR parameter string ("" means default).
function M.sgr(v)
  if v == nil then return "" end
  if type(v) == "table" then
    if getmetatable(v) == Style then return v:sgr() end
    return M.new(v):sgr()
  end
  if type(v) == "string" then
    if v:match("^[%d;]*$") then return v end
    return M.parse(v):sgr()
  end
  error("termlib.style: cannot convert " .. type(v) .. " to SGR")
end

M.Style = Style
M.attributes = ATTR_CODE
M.colors = BASE_COLORS

return M
