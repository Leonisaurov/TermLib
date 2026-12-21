local function classify(n)
  if n < 0 then return "neg" elseif n == 0 then return "zero" else return "pos" end
end
for _, n in ipairs({ -5, 0, 5 }) do print(n, classify(n)) end
local i = 0
while i < 3 do i = i + 1 end
print(i)
repeat i = i - 1 until i == 0
print(i)
for j = 1, 5 do io.write(j, " ") end print()
for j = 5, 1, -1 do io.write(j, " ") end print()
for j = 1, 10, 3 do io.write(j, " ") end print()
for j = 1.0, 2.5, 0.5 do io.write(j, " ") end print()
local t = {}
for k, v in pairs({ a = 1, b = 2, c = 3 }) do t[#t + 1] = k .. v end
table.sort(t) print(table.concat(t, ","))
local sum = 0
for _, v in ipairs({ 1, 2, 3, 4 }) do
  if v == 3 then break end
  sum = sum + v
end
print(sum)
local n = 0
for k = 1, 3 do
  for j = 1, 3 do
    if j == 2 then goto continue end
    n = n + 1
    ::continue::
  end
end
print(n)
local big = 0
for j = math.maxinteger - 2, math.maxinteger do big = big + 1 end
print(big)
for j = math.mininteger, math.mininteger + 2 do big = big + 1 end
print(big)
