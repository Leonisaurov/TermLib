local t = {}
for i = 1, 200000 do t[i] = (i * 7) % 1000 end
table.sort(t)
local s = 0
for i = 1, #t do s = s + t[i] end
print(s, t[1], t[#t])
