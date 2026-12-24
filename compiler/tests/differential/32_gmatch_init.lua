-- gmatch's init argument is relative like every other position
local sum = 0
for k in string.gmatch("10 20 30", "%d+", 3) do sum = sum + tonumber(k) end
print(sum)
sum = 0
for k in string.gmatch("11 21 31", "%d+", -4) do sum = sum + tonumber(k) end
print(sum)
print(string.gmatch("abc", "", 2)())
print(string.gmatch("abc", "%a", 99)())
