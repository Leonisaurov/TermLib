local t = { a = 1, [2] = "b", 3, 4 }
for k, v in pairs(t) do
  if type(v) == "number" then
    t[k] = v * 2
  elseif type(v) == "string" then
    t[k] = v:upper()
  end
end
local function fib(n)
  if n < 2 then return n end
  return fib(n - 1) + fib(n - 2)
end
print(fib(10), #t)
do
  local x <const> = 1
  local y <close> = setmetatable({}, { __close = function() end })
  print(x, type(y))
end
