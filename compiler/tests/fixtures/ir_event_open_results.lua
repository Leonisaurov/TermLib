local function event()
  EVENT = EVENT + 1
  return "coin", nil, 7, nil
end

local function emit(...)
  EMIT = EMIT + 1
  ORDER = EVENT >= EMIT
  return pack(...)
end
local function relay(prefix, ...)
  return prefix, ...
end
local function nested_assignment()
  local a, b, c, d, e = relay("assignment", event())
  local result = pack(a, b, c, d, e)
  return result
end
local function nested_table()
  local values = { "table-prefix", relay("table", event()) }
  local result = pack(values[1], values[2], values[3], values[4], values[5], values[6])
  return result
end
local function nested_return()
  return emit("pickup", relay("middle", relay("inner", event())))
end

return emit("pickup", event()), emit("pickup", (event())), emit(event(), "pickup"),
  nested_assignment(), nested_table(), nested_return()
