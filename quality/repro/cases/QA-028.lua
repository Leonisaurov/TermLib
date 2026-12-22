-- qa: QA-028
-- kind: run
-- severity: high
-- summary: ipairs does not follow __index (PUC iterates the metamethod values)
local t = setmetatable({}, { __index = function(_, i) if i <= 3 then return i * 10 end end })
local out = {}
for i, v in ipairs(t) do out[#out + 1] = i .. "=" .. v end
print(table.concat(out, ","))
