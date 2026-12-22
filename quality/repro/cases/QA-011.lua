-- qa: QA-011
-- kind: run
-- severity: medium
-- summary: a valid <close> variable in a multi-assignment is rejected at compile time
local function f() return 1, setmetatable({}, { __close = function() end }), 3 end
local w, y <close>, z = f()
print(w, z)
