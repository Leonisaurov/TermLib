-- qa: QA-016
-- kind: run
-- severity: low
-- summary: table.insert accepts a non-integer __len
local t = setmetatable({}, { __len = function() return "abc" end })
print((pcall(table.insert, t, 1)))
