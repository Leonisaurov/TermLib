-- TermLib: small JSON codec (pure Lua 5.1-5.5 and LuaJIT).
--
--   local json = require("termlib.json")
--   json.encode{ a = 1, list = json.array{ "x", "y" } }  --> {"a":1,"list":["x","y"]}
--   local value = json.decode('{"ok":true}')
--
-- Maps encode as objects; sequences encode as arrays. An empty table is an
-- object unless marked with json.array(). JSON null is json.null on both
-- directions (a missing key is simply omitted).

local M = {}

M.null = setmetatable({}, { __tostring = function() return "null" end })
local array_mt = { __jsontype = "array" }
M.array_mt = array_mt

--- Mark a table as a JSON array (needed for empty tables).
function M.array(list)
  return setmetatable(list or {}, array_mt)
end

local escapes = {
  ['"'] = '\\"', ["\\"] = "\\\\", ["\b"] = "\\b", ["\f"] = "\\f",
  ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t",
}

local function encode_string(value)
  return '"' .. value:gsub('[%z\1-\31"\\]', function(char)
    return escapes[char] or string.format("\\u%04x", char:byte())
  end) .. '"'
end

local function encode_number(value)
  if value ~= value or value == math.huge or value == -math.huge then
    error("json: cannot encode a non-finite number", 2)
  end
  if value == math.floor(value) and math.abs(value) < 1e15 then
    return string.format("%d", value)
  end
  return string.format("%.17g", value)
end

local function is_array(value)
  if getmetatable(value) == array_mt then return true end
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" then return false end
    count = count + 1
  end
  return count > 0 and count == #value
end

local encode

encode = function(value, out)
  local kind = type(value)
  if value == M.null or kind == "nil" then
    out[#out + 1] = "null"
  elseif kind == "boolean" then
    out[#out + 1] = value and "true" or "false"
  elseif kind == "number" then
    out[#out + 1] = encode_number(value)
  elseif kind == "string" then
    out[#out + 1] = encode_string(value)
  elseif kind == "table" then
    if is_array(value) then
      out[#out + 1] = "["
      for index, item in ipairs(value) do
        if index > 1 then out[#out + 1] = "," end
        encode(item, out)
      end
      out[#out + 1] = "]"
    else
      local keys = {}
      for key in pairs(value) do keys[#keys + 1] = tostring(key) end
      table.sort(keys)
      out[#out + 1] = "{"
      local first = true
      for _, key in ipairs(keys) do
        local item = value[key]
        if item ~= nil then
          if not first then out[#out + 1] = "," end
          first = false
          out[#out + 1] = encode_string(key)
          out[#out + 1] = ":"
          encode(item, out)
        end
      end
      out[#out + 1] = "}"
    end
  else
    error("json: cannot encode a " .. kind, 2)
  end
  return out
end

function M.encode(value)
  return table.concat(encode(value, {}))
end

-- ---------------------------------------------------------------------------
-- decode
-- ---------------------------------------------------------------------------

local function utf8_char(codepoint)
  if codepoint < 0x80 then return string.char(codepoint) end
  if codepoint < 0x800 then
    return string.char(0xC0 + math.floor(codepoint / 0x40), 0x80 + codepoint % 0x40)
  end
  if codepoint < 0x10000 then
    return string.char(0xE0 + math.floor(codepoint / 0x1000),
      0x80 + math.floor(codepoint / 0x40) % 0x40, 0x80 + codepoint % 0x40)
  end
  return string.char(0xF0 + math.floor(codepoint / 0x40000),
    0x80 + math.floor(codepoint / 0x1000) % 0x40,
    0x80 + math.floor(codepoint / 0x40) % 0x40, 0x80 + codepoint % 0x40)
end

local function decode_error(text, position, message)
  error(string.format("json: %s at byte %d near %q", message, position,
    text:sub(position, position + 20)), 0)
end

local decode_value

local function skip(text, position)
  local _, last = text:find("^[ \t\r\n]*", position)
  return (last or position - 1) + 1
end

local function decode_string_at(text, position)
  local out = {}
  local index = position + 1 -- skip the opening quote
  while true do
    local char = text:sub(index, index)
    if char == "" then decode_error(text, index, "unterminated string") end
    if char == '"' then return table.concat(out), index + 1 end
    if char == "\\" then
      local code = text:sub(index + 1, index + 1)
      local simple = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b",
        f = "\f", n = "\n", r = "\r", t = "\t" }
      if simple[code] then
        out[#out + 1] = simple[code]
        index = index + 2
      elseif code == "u" then
        local hex = text:sub(index + 2, index + 5)
        local codepoint = tonumber(hex, 16)
        if not codepoint then decode_error(text, index, "invalid \\u escape") end
        index = index + 6
        if codepoint >= 0xD800 and codepoint <= 0xDBFF then
          local low = text:match("^\\u(%x%x%x%x)", index)
          local low_value = low and tonumber(low, 16)
          if low_value and low_value >= 0xDC00 and low_value <= 0xDFFF then
            codepoint = 0x10000 + (codepoint - 0xD800) * 0x400 + (low_value - 0xDC00)
            index = index + 6
          end
        end
        out[#out + 1] = utf8_char(codepoint)
      else
        decode_error(text, index, "invalid escape")
      end
    else
      out[#out + 1] = char
      index = index + 1
    end
  end
end

local function decode_number_at(text, position)
  local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", position)
  local value = tonumber(number or "")
  if not value then decode_error(text, position, "invalid number") end
  return value, position + #number
end

local function decode_array_at(text, position)
  local list = M.array{}
  local index = skip(text, position + 1)
  if text:sub(index, index) == "]" then return list, index + 1 end
  while true do
    local value
    value, index = decode_value(text, index)
    list[#list + 1] = value
    index = skip(text, index)
    local char = text:sub(index, index)
    if char == "]" then return list, index + 1 end
    if char ~= "," then decode_error(text, index, "expected ',' or ']'") end
    index = skip(text, index + 1)
  end
end

local function decode_object_at(text, position)
  local map = {}
  local index = skip(text, position + 1)
  if text:sub(index, index) == "}" then return map, index + 1 end
  while true do
    if text:sub(index, index) ~= '"' then decode_error(text, index, "expected a key") end
    local key
    key, index = decode_string_at(text, index)
    index = skip(text, index)
    if text:sub(index, index) ~= ":" then decode_error(text, index, "expected ':'") end
    index = skip(text, index + 1)
    local value
    value, index = decode_value(text, index)
    map[key] = value
    index = skip(text, index)
    local char = text:sub(index, index)
    if char == "}" then return map, index + 1 end
    if char ~= "," then decode_error(text, index, "expected ',' or '}'") end
    index = skip(text, index + 1)
  end
end

decode_value = function(text, position)
  position = skip(text, position)
  local char = text:sub(position, position)
  if char == "" then decode_error(text, position, "unexpected end") end
  if char == '"' then return decode_string_at(text, position) end
  if char == "{" then return decode_object_at(text, position) end
  if char == "[" then return decode_array_at(text, position) end
  if char == "-" or char:match("%d") then return decode_number_at(text, position) end
  if text:sub(position, position + 3) == "true" then return true, position + 4 end
  if text:sub(position, position + 4) == "false" then return false, position + 5 end
  if text:sub(position, position + 3) == "null" then return M.null, position + 4 end
  decode_error(text, position, "unexpected character")
end

function M.decode(text)
  local value, position = decode_value(text, 1)
  position = skip(text, position)
  if position <= #text then decode_error(text, position, "trailing content") end
  return value
end

return M
