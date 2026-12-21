do
  local i = 1
  ::top::
  if i <= 3 then
    print("i", i)
    i = i + 1
    goto top
  end
end
for i = 1, 3 do
  if i == 2 then goto skip end
  print("v", i)
  ::skip::
end
local n = 0
do
  n = n + 1
  goto out
  n = n + 100
  ::out::
end
print(n)
local k = 0
::again::
k = k + 1
if k < 3 then goto again end
print(k)
local function find(t, want)
  for i, v in ipairs(t) do
    if v == want then return i end
  end
  return -1
end
print(find({ "a", "b", "c" }, "b"), find({ 1, 2 }, 9))
