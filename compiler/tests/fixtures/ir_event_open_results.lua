local function event()
  EVENT = EVENT + 1
  return "coin", nil, 7, nil
end

local function emit(...)
  EMIT = EMIT + 1
  ORDER = EVENT == EMIT
  return pack(...)
end

return emit("pickup", event()), emit("pickup", (event())), emit(event(), "pickup")
