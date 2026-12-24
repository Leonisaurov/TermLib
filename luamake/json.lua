-- luamake: minimal deterministic JSON encoder (Lua 5.1-5.5 compatible).
-- Arrays are marked with M.array(t); objects have string keys emitted in
-- sorted order, so machine-readable CLI output is stable for tests and UI.

local M = {}

local array_mt = { __jsontype = "array" }
local null_mt = { __jsontype = "null" }

function M.array(t)
  return setmetatable(t or {}, array_mt)
end

function M.null() return setmetatable({}, null_mt) end

local function escape(value)
  return '"' .. tostring(value):gsub('[%z\1-\31\\"]', function(char)
    if char == '"' then return '\\"' end
    if char == "\\" then return "\\\\" end
    if char == "\n" then return "\\n" end
    if char == "\r" then return "\\r" end
    if char == "\t" then return "\\t" end
    return string.format("\\u%04x", char:byte())
  end) .. '"'
end

local function encode_value(value, seen)
  local kind = type(value)
  if value == nil then return "null" end
  if kind == "boolean" then return value and "true" or "false" end
  if kind == "number" then
    if value ~= value or value == math.huge or value == -math.huge then
      error("json: cannot encode a non-finite number", 0)
    end
    if value == math.floor(value) then return string.format("%.0f", value) end
    return string.format("%.17g", value)
  end
  if kind == "string" then return escape(value) end
  if kind ~= "table" then error("json: cannot encode a " .. kind, 0) end
  local mt = getmetatable(value)
  if mt == null_mt then return "null" end
  if seen[value] then error("json: cyclic table", 0) end
  seen[value] = true
  local out = {}
  if mt == array_mt then
    for index = 1, #value do out[index] = encode_value(value[index], seen) end
    seen[value] = nil
    return "[" .. table.concat(out, ",") .. "]"
  end
  local keys = {}
  for key in pairs(value) do
    if type(key) ~= "string" then error("json: object keys must be strings", 0) end
    keys[#keys + 1] = key
  end
  table.sort(keys)
  for index, key in ipairs(keys) do
    out[index] = escape(key) .. ":" .. encode_value(value[key], seen)
  end
  seen[value] = nil
  return "{" .. table.concat(out, ",") .. "}"
end

function M.encode(value)
  return encode_value(value, {})
end

return M
