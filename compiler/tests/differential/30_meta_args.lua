-- Metamethod argument lists (the official events.lua contract): every
-- operator must pass exactly the operands Lua documents, converted or not,
-- with their original types.
local cap
local t = {}
local function f(op)
  return function(...) cap = { [0] = op, ... }; return (...) end
end
for _, op in ipairs({ "add", "sub", "mul", "div", "idiv", "mod", "unm", "pow",
                      "len", "band", "bor", "bxor", "shl", "shr", "bnot",
                      "lt", "le" }) do
  t["__" .. op] = f(op)
end
local b = setmetatable({}, t)
local a = setmetatable({}, t)

local function checkcap(expected)
  local ok = #cap + 1 == #expected
  local detail = {}
  for i = 1, #expected do
    if cap[i - 1] ~= expected[i] or math.type(cap[i - 1]) ~= math.type(expected[i]) then
      ok = false
      detail[#detail + 1] = string.format("[%d] %s~=%s", i - 1,
        tostring(cap[i - 1]), tostring(expected[i]))
    end
  end
  print(expected[1], ok, table.concat(detail, " "))
end

assert(b + 5 == b); checkcap{ "add", b, 5 }
assert(5.2 + b == 5.2); checkcap{ "add", 5.2, b }
assert(b + '5' == b); checkcap{ "add", b, '5' }
assert(5 + b == 5); checkcap{ "add", 5, b }
assert('5' + b == '5'); checkcap{ "add", '5', b }
b = b - 3; assert(getmetatable(b) == t); checkcap{ "sub", b, 3 }
assert(5 - a == 5); checkcap{ "sub", 5, a }
assert('5' - a == '5'); checkcap{ "sub", '5', a }
assert(a * a == a); checkcap{ "mul", a, a }
assert(a / 0 == a); checkcap{ "div", a, 0 }
assert(a / 0.0 == a); checkcap{ "div", a, 0.0 }
assert(a % 2 == a); checkcap{ "mod", a, 2 }
assert(a // (1 / 0) == a); checkcap{ "idiv", a, 1 / 0 }
;(function() assert(a & "hi" == a) end)(); checkcap{ "band", a, "hi" }
;(function() assert(10 & a == 10) end)(); checkcap{ "band", 10, a }
;(function() assert(a | 10 == a) end)(); checkcap{ "bor", a, 10 }
assert(a | "hi" == a); checkcap{ "bor", a, "hi" }
assert("hi" ~ a == "hi"); checkcap{ "bxor", "hi", a }
;(function() assert(10 ~ a == 10) end)(); checkcap{ "bxor", 10, a }
assert(-a == a); checkcap{ "unm", a, a }
assert(a ^ 4.0 == a); checkcap{ "pow", a, 4.0 }
assert(a ^ '4' == a); checkcap{ "pow", a, '4' }
assert(4 ^ a == 4); checkcap{ "pow", 4, a }
assert('4' ^ a == '4'); checkcap{ "pow", '4', a }
assert(#a == a); checkcap{ "len", a, a }
assert(~a == a); checkcap{ "bnot", a, a }
assert(a << 3 == a); checkcap{ "shl", a, 3 }
assert(1.5 >> a == 1.5); checkcap{ "shr", 1.5, a }
assert(5.0 > a); checkcap{ "lt", a, 5.0 }
assert(a >= 10); checkcap{ "le", 10, a }
assert(a <= -10.0); checkcap{ "le", a, -10.0 }
assert(a < -10); checkcap{ "lt", a, -10 }
