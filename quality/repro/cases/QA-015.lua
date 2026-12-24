-- qa: QA-015
-- kind: run
-- severity: medium
-- summary: table.sort accepts an invalid order function and a huge __len
print((pcall(table.sort, { 1, 2, 3, 4 }, function() return true end)))
local a = setmetatable({}, { __len = function() return math.maxinteger end })
print((pcall(table.sort, a)))
