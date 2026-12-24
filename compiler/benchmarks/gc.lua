local total = 0
for round = 1, 200 do
  local t = {}
  for i = 1, 1000 do
    t[i] = { id = i, name = "n" .. i }
  end
  for i = 1, 1000 do
    total = total + t[i].id
  end
end
print(total)
