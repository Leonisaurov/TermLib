-- qa: QA-022
-- kind: run
-- severity: medium
-- summary: __eq is not consulted on the first operand when the metatables differ
local a = setmetatable({}, { __eq = function() return true end })
local b = setmetatable({}, { __eq = function() return true end })
print(a == b, a == a)
