-- Minimal deterministic JSON encoder (objects keep insertion order).
local M = {}

local function is_array(t)
  local n = 0
  for k in pairs(t) do
    if type(k) ~= "number" then return false end
    n = n + 1
  end
  return n == #t
end

local function encode(v, out)
  local tv = type(v)
  if tv == "nil" then out[#out + 1] = "null"
  elseif tv == "boolean" then out[#out + 1] = tostring(v)
  elseif tv == "number" then
    if v ~= v or v == math.huge or v == -math.huge then out[#out + 1] = '"' .. tostring(v) .. '"'
    elseif math.type(v) == "integer" then out[#out + 1] = string.format("%d", v)
    else out[#out + 1] = string.format("%.17g", v) end
  elseif tv == "string" then
    out[#out + 1] = '"' .. v:gsub('[%z\1-\31\\"]', function(c)
      if c == '"' then return '\\"' elseif c == "\\" then return "\\\\"
      elseif c == "\n" then return "\\n" elseif c == "\t" then return "\\t"
      elseif c == "\r" then return "\\r" else return string.format("\\u%04x", c:byte()) end
    end) .. '"'
  elseif tv == "table" then
    if is_array(v) then
      out[#out + 1] = "["
      for i = 1, #v do
        if i > 1 then out[#out + 1] = "," end
        encode(v[i], out)
      end
      out[#out + 1] = "]"
    else
      out[#out + 1] = "{"
      local first = true
      for k, val in pairs(v) do
        if not first then out[#out + 1] = "," end
        first = false
        encode(tostring(k), out)
        out[#out + 1] = ":"
        encode(val, out)
      end
      out[#out + 1] = "}"
    end
  else out[#out + 1] = '"<' .. tv .. '>"' end
end

function M.encode(v)
  local out = {}
  encode(v, out)
  return table.concat(out)
end

-- Strict decoder: objects, arrays, strings with escapes, numbers,
-- true/false/null. Returns nil, message on malformed input.
local function skip_ws(s, i)
  return (s:find("[^ \t\r\n]", i)) or (#s + 1)
end

local escapes = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b",
  f = "\f", n = "\n", r = "\r", t = "\t" }

local function decode_value(s, i)
  i = skip_ws(s, i)
  local c = s:sub(i, i)
  if c == "{" then
    local obj, j = {}, i + 1
    j = skip_ws(s, j)
    if s:sub(j, j) == "}" then return obj, j + 1 end
    while true do
      local key, msg
      key, j, msg = decode_value(s, j)
      if key == nil then return nil, msg end
      if s:sub(skip_ws(s, j), skip_ws(s, j)) ~= ":" then return nil, "expected ':' at " .. j end
      j = skip_ws(s, skip_ws(s, j) + 1)
      local val
      val, j, msg = decode_value(s, j)
      if val == nil and msg then return nil, msg end
      obj[key] = val
      j = skip_ws(s, j)
      local sep = s:sub(j, j)
      if sep == "}" then return obj, j + 1 end
      if sep ~= "," then return nil, "expected ',' or '}' at " .. j end
      j = j + 1
    end
  elseif c == "[" then
    local arr, j = {}, i + 1
    j = skip_ws(s, j)
    if s:sub(j, j) == "]" then return arr, j + 1 end
    while true do
      local val, msg
      val, j, msg = decode_value(s, j)
      if val == nil and msg then return nil, msg end
      arr[#arr + 1] = val
      j = skip_ws(s, j)
      local sep = s:sub(j, j)
      if sep == "]" then return arr, j + 1 end
      if sep ~= "," then return nil, "expected ',' or ']' at " .. j end
      j = j + 1
    end
  elseif c == '"' then
    local parts, j = {}, i + 1
    while true do
      local plain, stop = s:match("^([^\"\\]*)(.)", j)
      if not plain then return nil, "unterminated string at " .. i end
      parts[#parts + 1] = plain
      if stop == '"' then return table.concat(parts), j + #plain + 1 end
      -- backslash escape
      local e = s:sub(j + #plain + 1, j + #plain + 1)
      if e == "u" then
        local hex = s:sub(j + #plain + 2, j + #plain + 5)
        local cp = tonumber(hex, 16)
        if not cp then return nil, "bad \\u escape at " .. j end
        parts[#parts + 1] = utf8.char(cp)
        j = j + #plain + 6
      else
        local rep = escapes[e]
        if not rep then return nil, "bad escape \\" .. e .. " at " .. j end
        parts[#parts + 1] = rep
        j = j + #plain + 2
      end
    end
  elseif c == "t" and s:sub(i, i + 3) == "true" then return true, i + 4
  elseif c == "f" and s:sub(i, i + 4) == "false" then return false, i + 5
  elseif c == "n" and s:sub(i, i + 3) == "null" then return nil, i + 4
  else
    local num = s:match("^-?%d+%.?%d*[eE]?[-+]?%d*", i)
    if num and num ~= "" then return tonumber(num), i + #num end
    return nil, "unexpected byte at " .. i
  end
end

function M.decode(s)
  local value, i = decode_value(s, 1)
  if value == nil and type(i) == "string" then return nil, i end
  i = skip_ws(s, i)
  if i <= #s then return nil, "trailing data at " .. i end
  return value
end

return M
