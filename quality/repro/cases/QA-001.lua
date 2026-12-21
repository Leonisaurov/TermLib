-- qa: QA-001
-- kind: run
-- severity: critical
-- summary: pairs() honours __pairs and smashes a 2-slot buffer with a 3-result call
local t = setmetatable({}, { __pairs = function() return next, {}, nil end })
for _ in pairs(t) do end
print("survived")
