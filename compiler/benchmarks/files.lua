-- File manipulation: writing, reading back line by line and removing a
-- temporary file many times.
local path = os.tmpname()
local total = 0
for round = 1, 8 do
  local f = assert(io.open(path, "wb"))
  for i = 1, 400 do f:write("line ", i, " of round ", round, "\n") end
  f:close()
  local g = assert(io.open(path, "rb"))
  for line in g:lines() do total = total + #line end
  g:close()
  local h = assert(io.open(path, "rb"))
  local data = h:read("*a")
  h:close()
  total = total + #data
end
os.remove(path)
print(total)
