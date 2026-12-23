-- Repeated dynamic loads for the compile-cost profile (G11.3).
--
-- Run it compiled in dynamic mode with LUANC_DYNPROFILE pointing at a
-- file, then aggregate the log with compiler/tools/dynprofile.lua:
--
--   lua compiler/tools/luanc.lua run --aot=dynamic compiler/tests/dynamic/profile.lua
--
-- The first loop compiles N unique chunks (a miss each), the second loads
-- the same ones again (cache hits), so the log separates both costs.

local N = tonumber(os.getenv("DYNPROFILE_N") or "20")

local funcs = {}
for i = 1, N do
  local f = assert(load("return " .. i))
  funcs[i] = f
  assert(f() == i)
end
for i = 1, N do
  assert(load("return " .. i)() == i)
end
print("dynamic profile: " .. N .. " unique + " .. N .. " cached loads")
