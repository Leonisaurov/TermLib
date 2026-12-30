local captured, closed = 7, 0

do
  local resource <close> = setmetatable({}, {
    __close = function() closed = closed + 1 end,
  })
end

local function read_after_close()
  return captured + closed
end

local total = 0
for i = 1, 4 do
  total = total + i
end

return #"λ", read_after_close(), closed, total
