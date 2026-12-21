-- Generated bindings are ordinary native modules: compare them with the
-- runtime' own math library for the same inputs.
local c = require("cmath")

local cases = { 0.5, 1, 2, 9, 16, 2.25, 1e6 }
for _, x in ipairs(cases) do
  assert(c.sqrt(x) == math.sqrt(x), "sqrt " .. x)
  assert(c.ceil(x) == math.ceil(x), "ceil " .. x)
  assert(c.floor(x) == math.floor(x), "floor " .. x)
end
for _, p in ipairs({ { 2, 10 }, { 9, 0.5 }, { 2.5, 3 } }) do
  assert(c.pow(p[1], p[2]) == p[1] ^ p[2], "pow")
  assert(c.hypot(p[1], p[2]) == math.sqrt(p[1] * p[1] + p[2] * p[2]), "hypot")
  assert(c.fmod(p[1], p[2]) == p[1] % p[2] or p[2] == 0, "fmod")
end
print("bindings ok")
