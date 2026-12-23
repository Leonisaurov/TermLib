-- Yields through pcall and xpcall: the nested-resume pattern of the
-- official coroutine.lua.  Every step is printed so a divergence from the
-- reference is located exactly.
--
--   lua5.4 compiler/tests/probe/yield_across_c.lua          (reference)
--   lua compiler/tools/luanc.lua compile compiler/tests/probe/yield_across_c.lua \
--     --root compiler/src --aot=dynamic -o /tmp/yac && /tmp/yac

local f = function (s, i) return coroutine.yield(i) end
local f1 = coroutine.wrap(function ()
  return xpcall(pcall, function (...) return ... end,
    function ()
      local s = 0
      for i in f, nil, 1 do pcall(function () s = s + i end) end
      error({s})
    end)
end)
print("first", f1())
for i = 1, 10 do print("step", i, f1(i)) end
local r1, r2, v = f1(nil)
print("last", r1, r2, type(v), type(v) == "table" and v[1] or v)
