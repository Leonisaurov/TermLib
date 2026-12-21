local sum = 0
local x = 0
for i = 1, 5000000 do
  x = (x + i * 3) % 1000003
  sum = sum + x
end
print(sum)
