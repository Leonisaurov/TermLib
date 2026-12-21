local t = {}
local sum = 0
for i = 1, 2000000 do
  t[i] = function() return i end
  sum = sum + t[i]()
end
print(sum, #t)
