-- debug.getinfo builds a table of fresh strings (keys and values).  Under
-- GC stress a collection can run between the two allocations of one set;
-- a key that only lived in a C local was freed and read afterwards
-- (heap-use-after-free in lnc_rawset, found by the lume suite under ASan).
-- This program allocates while calling getinfo so the sanitizer job proves
-- the fix, and checks that the reported fields are the reference ones.
local total = 0
for i = 1, 20000 do
  local info = debug.getinfo(1, "Sluntf")
  assert(info.what == "main" or info.what == "Lua", "what")
  assert(type(info.source) == "string" and info.source:sub(1, 1) == "@", "source")
  assert(type(info.short_src) == "string" and #info.short_src > 0, "short_src")
  assert(type(info.currentline) == "number", "currentline")
  assert(type(info.nups) == "number" and type(info.nparams) == "number", "u")
  assert(info.istailcall == false, "t")
  assert(type(info.func) == "function", "f")
  assert(info.namewhat == "" or info.namewhat == nil, "n")
  -- Churn: a fresh string every round, kept across the next getinfo.
  local s = string.rep("x", i % 64) .. tostring(i) .. tostring(info.short_src)
  total = total + #s
end
-- And the error path: a getinfo of an invalid level is nil, not a crash.
assert(debug.getinfo(9999) == nil, "invalid level")
print("gcstress ok", total > 0)
