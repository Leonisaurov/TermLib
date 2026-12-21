-- Document parsing with the string pattern library: scanning a large
-- generated text with matches, captures and iteration.
local lines = {}
for i = 1, 4000 do
  lines[i] = string.format("key%d = value%d; tag=%s; weight=%d.%d",
    i, i, (i % 3 == 0) and "alpha" or (i % 3 == 1) and "beta" or "gamma", i % 100, i % 10)
end
local text = table.concat(lines, "\n")

local sum, keys, tags = 0, 0, 0
for round = 1, 6 do
  for line in text:gmatch("[^\n]+") do
    local k, v = line:match("^(%w+)%s*=%s*(%w+)")
    local tag = line:match("tag=(%a+)")
    local w = line:match("weight=(%d+%.%d+)")
    if k and v then keys = keys + #k end
    if tag then tags = tags + #tag end
    if w then sum = sum + tonumber(w) end
  end
end
-- and a gsub rewrite of the whole document
local rewritten = text:gsub("tag=(%a+)", function(t) return "tag=" .. t:upper() end)
print(sum, keys, tags, #rewritten)
