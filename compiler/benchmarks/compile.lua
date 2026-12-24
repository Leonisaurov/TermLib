-- Compiling Lua code with LuaNC itself (frontend + IR + optimizer, no C
-- toolchain): the compiler compiled and run natively against the same
-- work interpreted.
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
-- Only the interpreted run needs a search path: a native executable has
-- the modules compiled in (and no package.path).
if package.path then
  package.path = here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path
end

local driver = require("luanc.driver")

local parts = { "local t = {}" }
for i = 1, 120 do
  parts[#parts + 1] = string.format(
    "local x%d = %d + %d * 2\nif x%d > 10 then t[%d] = x%d else t[%d] = -x%d end", i, i, i, i, i, i, i, i)
end
parts[#parts + 1] = "return t"
local src = table.concat(parts, "\n")

local functions, instrs = 0, 0
for _ = 1, 8 do
  local result = driver.compile_string(src, "@bench.lua", { emit = "ir" })
  functions = functions + #result.ir.functions
  for _, fn in ipairs(result.ir.functions) do
    for _, b in ipairs(fn.blocks) do instrs = instrs + #b.instrs end
  end
end
print(functions, instrs)
