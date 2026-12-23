-- Math library: trigonometry, logarithms, angle conversion, modf and ult,
-- including the integer/float distinction the reference keeps.
local function show(tag, ...)
  local parts = {}
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if math.type(v) == "integer" then
      parts[i] = ("%di"):format(v)
    elseif type(v) == "number" then
      -- 14 digits: libm implementations differ in the last ulp across
      -- architectures, and the cross job compares an ARM64 build with the
      -- x86-64 reference.
      parts[i] = ("%.14g"):format(v)
    else
      parts[i] = tostring(v)
    end
  end
  print(tag, table.concat(parts, " "))
end

show("sin", math.sin(0), math.sin(math.pi / 2))
show("cos", math.cos(0), math.cos(math.pi))
show("tan", math.tan(0), math.tan(math.pi / 4))
show("asin", math.asin(0), math.asin(1))
show("acos", math.acos(1), math.acos(0))
show("atan1", math.atan(0), math.atan(1))
show("atan2", math.atan(1, 2), math.atan(-1, -1))
show("exp", math.exp(0), math.exp(1), math.exp(-1))
show("log", math.log(math.exp(1)), math.log(8, 2), math.log(100, 10), math.log(9, 3))
show("deg", math.deg(math.pi), math.deg(math.pi / 2))
show("rad", math.rad(180), math.rad(90))

show("modf", math.modf(3.7))
show("modf neg", math.modf(-3.7))
show("modf int", math.modf(3))
show("modf inf", math.modf(math.huge))

show("ult", math.ult(1, 2), math.ult(2, 1), math.ult(-1, 2), math.ult(2, -1),
  math.ult(math.mininteger, math.maxinteger), math.ult(0, 0))

-- Every new function rejects a non-number argument (the exact wording is
-- covered by 08_errors.lua, not contracted here).
for _, bad in ipairs({ "sin", "cos", "tan", "asin", "acos", "atan", "exp", "log", "deg", "rad", "modf", "ult" }) do
  print("error " .. bad, (pcall(math[bad], "x")))  -- the message text is not contracted
end

-- math.random is xoshiro256** with the reference's seeding: a seeded
-- sequence is bit-identical (official math.lua checks it too)
math.randomseed(1007)
print(math.random(0))
print(math.random())
math.randomseed(1, 2)
print(math.random(10), math.random(5, 9), math.random(-3, 3))
print(math.randomseed(42))
