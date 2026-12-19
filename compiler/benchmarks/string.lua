local parts = {}
for i = 1, 20000 do parts[i] = "item-" .. i .. ":" .. (i % 7) end
local s = table.concat(parts, ",")
local n = 0
for w in s:gmatch("%a+") do n = n + #w end
local t = s:gsub("item", "I")
print(#s, n, #t)
