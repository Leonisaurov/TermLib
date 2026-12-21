-- qa: QA-017
-- kind: run
-- severity: medium
-- summary: valid Lua is rejected with "function or expression needs too many registers" (no line:col)
-- Reduced from fuzz seed 41 at -O1; PUC Lua 5.4 parses it.
while n2 > 0 do
n2 = n2 - 1
for i1 = 1, 4 do
local n3 = ((math.tointeger(2^53) or 0) & (math.tointeger((r1 + i1)) or 0))
end
end
local s1 = string.format("%d", math.tointeger(math.maxinteger) or 0)
if (((-3 + 0.5) < r1) and (r1 < (-3 + 0.5))) then
local s2 = ("0"):rep(2)
local s3 = ((""):rep(2) .. s2)
else
if (((math.tointeger(n1) or 0) & 1) == 0) then
local n4 = 4
while n4 > 0 do
n4 = n4 - 1
for i2 = 1, 2 do
if ((r1 - n1) < math.mininteger) then
local ok3, v3 = pcall(function() return i2 // (((math.tointeger(i2) or 0) << ((math.tointeger(-0.0) or 0) & 7)) % 3) end)
if not ok3 then v3 = 0 end
else
local function f1(a, b) if a < b then return a + b, a else return b, b - a end end
local r3, r4 = f1((7 % (math.abs(n2) + 1)), ((math.tointeger(n2) or 0) << ((math.tointeger(1e10) or 0) & 7)))
local s4 = s1
end
end
end
for i3 = 1, 1 do
local n5 = 4
while n5 > 0 do
n5 = n5 - 1
local function f2(a, b) if a < b then return a + b, a else return b, b - a end end
local r5, r6 = f2((r1 % (math.abs(i3) + 1)), (r1 + -0.0))
end
for i4 = 1, 3 do
if (((math.tointeger((-0.0 % (math.abs(r1) + 1))) or 0) & 1) == 0) then
local t2 = { ((math.tointeger(5) or 0) & (math.tointeger(r2) or 0)), x = s1 }
if ((n1 // (math.abs(2) + 1)) == r2) then
local n6 = 3
while n6 > 0 do
n6 = n6 - 1
if (((math.tointeger(2) or 0) & (math.tointeger(0) or 0)) < ((math.tointeger(10) or 0) ~ (math.tointeger(2) or 0))) then
local s5 = s1
if ("0" ~= "") then
if (3 == r2) then
local n7 = 3
local ok4, v4 = pcall(function() return (1 * n2) // ((3 * 7) % 3) end)
if not ok4 then v4 = 0 end
local ok5, v5 = pcall(function() return r2 // ((0.5 * 255) % 3) end)
if not ok5 then v5 = 0 end
end
local t4 = { math.huge, 10, (-3 % (math.abs(i3) + 1)), k = "10", k = s5 }
else
local ok6, v6 = pcall(function() return n4 // ((255 % (math.abs(1e10) + 1)) % 3) end)
if not ok6 then v6 = 0 end
end
else
if (3 < ((math.tointeger(-1) or 0) >> ((math.tointeger(n4) or 0) & 7))) then
if (((math.tointeger(((math.tointeger(255) or 0) << ((math.tointeger(7) or 0) & 7))) or 0) & 1) == 0) then
local n8 = (((math.tointeger(n4) or 0) >> ((math.tointeger(2^53) or 0) & 7)) + (0.1 // (math.abs(n4) + 1)))
else
local n9 = 2
while n9 > 0 do
n9 = n9 - 1
for i5 = 1, 4 do
i5 = n4
end
end
local n10 = 1
while n10 > 0 do
n10 = n10 - 1
if (((math.tointeger(10) or 0) & (math.tointeger(-1) or 0)) == -1) then
if ((n4 - n5) < ((math.tointeger(n5) or 0) >> ((math.tointeger(n2) or 0) & 7))) then
if ((r2 % (math.abs(0.5) + 1)) == (n5 + -3)) then
local function f3(a, b) if a < b then return a + b, a else return b, b - a end end
local r7, r8 = f3(((math.tointeger(0.1) or 0) >> ((math.tointeger(i4) or 0) & 7)), (10 - i3))
else
for i6 = 1, 3 do
if (((math.tointeger((3 * 0.5)) or 0) & 1) == 0) then
local function f4(a, b) if a < b then return a + b, a else return b, b - a end end
local r9, r10 = f4(2, ((math.tointeger(i3) or 0) | (math.tointeger(-3) or 0)))
else
local n11 = 4
while n11 > 0 do
n11 = n11 - 1
local n12 = 2
end
end
local n13 = r1
end
for i8 = 1, 4 do
if (n4 < i4) then
local n16 = 4
while n16 > 0 do
n16 = n16 - 1
local ok10, v10 = pcall(function() return (i7 * 7) // ((r1 * math.maxinteger) % 3) end)
local n18 = 1
while n18 > 0 do
n18 = n18 - 1
local function f5(a, b) if a < b then return a + b, a else return b, b - a end end
local r11, r12 = f5(((math.tointeger(0) or 0) & (math.tointeger(n5) or 0)), ((math.tointeger(n5) or 0) >> ((math.tointeger(math.mininteger) or 0) & 7)))
end
end
else
local ok11, v11 = pcall(function() return r2 // ((r1 * i7) % 3) end)
if not ok11 then v11 = 0 end
end
end
end
end
end
end
end
local function f6(a, b) if a < b then return a + b, a else return b, b - a end end
local r13, r14 = f6(((math.tointeger(n1) or 0) >> ((math.tointeger(n5) or 0) & 7)), (r2 // (math.abs(math.mininteger) + 1)))
else
i3 = (((math.tointeger(math.huge) or 0) << ((math.tointeger(i4) or 0) & 7)) * n2)
end
local ok12, v12 = pcall(function() return ((math.tointeger(n4) or 0) & (math.tointeger(0.1) or 0)) // (n5 % 3) end)
if not ok12 then v12 = 0 end
end
end
else
local t5 = { (n1 - n5), r2, k = tostring(r2), n = string.upper("abc") }
if (((math.tointeger(n2) or 0) & 1) == 0) then
if ((10 - n5) < (r2 - math.mininteger)) then
for i9 = 1, 2 do
if ((2 < (r1 % (math.abs(-0.0) + 1))) and ((r1 % (math.abs(-0.0) + 1)) < 2)) then
local ok13, v13 = pcall(function() return ((math.tointeger(i9) or 0) & (math.tointeger(math.mininteger) or 0)) // (2^31 % 3) end)
if not ok13 then v13 = 0 end
else
end
end
local function f8(a, b) if a < b then return a + b, a else return b, b - a end end
local r17, r18 = f8((i3 + 255), i4)
else
local function f9(a, b) if a < b then return a + b, a else return b, b - a end end
local r19, r20 = f9(n1, 255)
end
else
local n19 = math.huge
end
end
else
local n20 = 1
while n20 > 0 do
n20 = n20 - 1
local ok14, v14 = pcall(function() return ((math.tointeger(n1) or 0) >> ((math.tointeger(1.5) or 0) & 7)) // (r2 % 3) end)
if not ok14 then v14 = 0 end
end
end
local n21 = ((math.tointeger(n4) or 0) << ((math.tointeger(-0.0) or 0) & 7))
end
end
else
n1 = ((math.tointeger(n1) or 0) >> ((math.tointeger(((math.tointeger(n2) or 0) | (math.tointeger(r1) or 0))) or 0) & 7))
r2 = ((math.tointeger(((math.tointeger(r2) or 0) ~ (math.tointeger(0) or 0))) or 0) ~ (math.tointeger(5) or 0))
end
end
if ((7 * n2) == ((math.tointeger(n2) or 0) | (math.tointeger(r1) or 0))) then
local s8 = string.sub("a", 2, -1)
else
r2 = (((math.tointeger(r2) or 0) & (math.tointeger(math.mininteger) or 0)) * ((math.tointeger(n1) or 0) & (math.tointeger(r2) or 0)))
local t6 = { (7 % (math.abs(math.maxinteger) + 1)), ((math.tointeger(math.maxinteger) or 0) << ((math.tointeger(r1) or 0) & 7)), k = string.sub(s1, 2, -1), x = string.upper("") }
end
local n22 = 4
while n23 > 0 do
n23 = n23 - 1
for i11 = 1, 4 do
for i12 = 1, 3 do
i11 = ((math.tointeger(i11) or 0) << ((math.tointeger(i11) or 0) & 7))
local s9 = string.sub("x y", 2, -1)
end
end
end
local t8 = { math.huge, math.mininteger, (n23 * 7), k = "a", k = ("10" .. s1) }
local g2 = function(x) return x * 2 end
local r21 = g2((2 // (math.abs(n22) + 1)))
n22 = -0.0
s1 = s1 .. "aa bb"
local n24 = n1
