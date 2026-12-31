-- Integer modulo lowering and generic fallback both follow Lua 5.4 rules.
local n = tonumber(arg[1]) or 128
local checksum = 0
for i = 1, n do
  checksum = (checksum + (i % 997) * (i % 97)) % 1000000007
end
print(checksum)
print(-11 % 5, 11 % -5, -11 % -5, -11 % 5.0)
print(-9223372036854775808 % -1)

local function generic_mod(a, b) return a % b end
print(generic_mod(-11, 5), generic_mod(11, -5))
local mt = { __mod = function() return "metamethod" end }
print(setmetatable({}, mt) % 5)
local ok = pcall(function() return 1 % 0 end)
print(ok)
