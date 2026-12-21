-- pairs still honours __pairs in Lua 5.4 (only __ipairs was removed), and the
-- native pairs used to call it into a 2-slot buffer (stack smashing, QA-001).
local calls = 0
local t = setmetatable({ a = 1 }, {
  __pairs = function()
    calls = calls + 1
    return next, {}, nil
  end,
})
local seen = {}
for k, v in pairs(t) do seen[k] = v end
print("a", seen.a, calls)

-- next itself still works, including the end-of-iteration nil.
local u = { x = 1, y = 2 }
local count = 0
for _ in pairs(u) do count = count + 1 end
print(count)
