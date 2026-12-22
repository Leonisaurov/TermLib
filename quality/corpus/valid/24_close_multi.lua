-- Quality corpus: to-be-closed variables in multi-assignment position.
-- (The official suite's locals.lua:227 uses this shape.)
local function f() return 1, setmetatable({}, { __close = function() end }), 3 end
local w, y <close>, z = f()
print("close-multi", w, z)
