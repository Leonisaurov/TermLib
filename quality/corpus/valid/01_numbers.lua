-- Quality corpus: integer/float semantics, coercions, overflow, comparisons.
-- Deterministic: tagged CASE lines, no addresses, no hash order, no NaN text.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  return tostring(v)
end
local function C(tag, f)
  io.write("CASE ", tag, "\n")
  local r = table.pack(pcall(f))
  if not r[1] then
    if type(r[2]) == "string" then print("  ERROR <string>") else print("  ERROR " .. fmt(r[2])) end
    return
  end
  local parts = {}
  for i = 2, r.n do parts[#parts + 1] = fmt(r[i]) end
  print("  " .. table.concat(parts, "\t"))
end

C("int.literal.max", function() return 9223372036854775807, 0x7fffffffffffffff end)
C("int.literal.wrap", function() return 0xffffffffffffffff, 0x8000000000000000 end)
C("int.overflow.add", function() return math.maxinteger + 1, math.mininteger - 1 end)
C("int.overflow.mul", function() return math.maxinteger * 2, math.mininteger * -1 end)
C("int.div.minint", function() return math.mininteger // -1, math.mininteger % -1 end)
C("int.div.signs", function() return -7 // 2, 7 // -2, -7 % 3, 7 % -3 end)
C("int.div.zero", function() return 1 // 0 end)
C("int.mod.zero", function() return 1 % 0 end)
C("float.div.zero", function() return 1.0 // 0 end)
C("float.mod.zero", function() return 1.0 % 0 end)
C("float.div", function() return 7.0 // 2, 7 // 2.0, 7.5 % 2, -7.5 % 2 end)
C("float.specials", function() return 1/0, -1/0, (0/0) ~= (0/0), math.type(0/0) end)
C("float.tostring", function() return tostring(1.0), tostring(-0.0), tostring(0.1), tostring(3/2), tostring(4/2) end)
C("float.tostring.big", function() return tostring(1e300), tostring(1e16), tostring(2^63) end)
C("hex.float", function() return 0x1p4, 0x.8p1, 0x10, 0x1.8 end)
C("math.type", function() return math.type(1), math.type(1.0), math.type("1") end)
C("cmp.int.float", function() return 1 == 1.0, 2^53 == 2^53 + 1, math.maxinteger < 2^63, math.maxinteger == 2^63 end)
C("cmp.mixed.exact", function() return math.mininteger < -2^63, math.maxinteger + 0.0 == math.maxinteger end)
C("coerce.arith", function() return "10" + 1, "10" * "2", "0x10" + 0, "1e2" + 0 end)
C("coerce.bad", function() return "abc" + 1 end)
C("coerce.div", function() return "10" // "3", "7" % "2" end)
C("bitwise.shift", function() return 1 << 63, 1 << 64, -1 >> 1, 1 << -1 end)
C("bitwise.ops", function() return 5 & 3, 5 | 3, 5 ~ 3, ~0 end)
C("bitwise.float", function() return 3.0 | 0 end)
C("bitwise.noint", function() return 1.5 | 0 end)
C("tointeger", function() return math.tointeger(3.0), math.tointeger(3.5), math.tointeger("3"), math.tointeger(2^63) end)
C("format.int.from.float", function() return string.format("%d", 3.0) end)
C("format.int.from.badfloat", function() return string.format("%d", 3.5) end)
C("tonumber.base", function() return tonumber("10", 2), tonumber("z", 36), tonumber("ff", 16) end)
C("tonumber.spaces", function() return tonumber(" 10 "), tonumber("1e"), tonumber("0x"), tonumber("") end)
C("tonumber.hex", function() return tonumber("0x10"), tonumber("0x1p4") end)
C("abs.minint", function() return math.abs(math.mininteger) end)
C("floor.ceil.huge", function() return math.floor(2^62), math.ceil(-2^62), math.floor(-0.0), math.ceil(0.5) end)
C("fmod", function() return math.fmod(7, 3), math.fmod(-7, 3), math.fmod(7, -3), math.fmod(7.5, 2) end)
C("maxmin", function() return math.max(1, 2.5, 2), math.min(1, 2.5, 2) end)
C("sqrt.neg", function() return math.sqrt(-1) end)
C("for.int.overflow", function()
  local n = 0
  for i = math.maxinteger - 2, math.maxinteger do n = n + 1 end
  return n
end)
C("for.int.min", function()
  local n = 0
  for i = math.mininteger, math.mininteger + 2 do n = n + 1 end
  return n
end)
C("for.float.step", function()
  local acc = 0
  for i = 1.0, 2.5, 0.5 do acc = acc + i end
  return acc
end)
C("for.zero.step", function() return (function() local n = 0 for i = 1, 10, 0 do n = n + 1 if n > 3 then break end end return n end)() end)
C("for.string.bound", function() return (function() local n = 0 for i = 1, "3" do n = n + 1 end return n end)() end)
C("concat.number", function() return 1 .. 2 end)
C("concat.float", function() return 1.5 .. "x", 1.0 .. "" end)
C("eq.int.str", function() return 1 == "1", "1" == 1 end)
C("lt.mixed", function() return 1 < 1.5, 2 < 1.5, -1 < math.mininteger + 0.0 end)
