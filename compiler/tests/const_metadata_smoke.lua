local function make_total(total)
  local adjustment = 2
  return function(extra)
    local result = total + adjustment + extra
    return result
  end
end

local add = make_total(38)
print(add(2))
