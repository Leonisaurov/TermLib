-- Quality corpus: math library edges (no math.random: its sequence differs
-- by documented design, L-014).
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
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

C("constants", function() return math.pi, math.huge, -math.huge, math.maxinteger, math.mininteger end)
C("floor.integer", function() return math.floor(3), math.type(math.floor(3)) end)
C("floor.float", function() return math.floor(3.7), math.ceil(3.2), math.floor(-3.2), math.ceil(-3.7) end)
C("floor.boundary", function()
  return math.floor(2^63), math.type(math.floor(2^63)),
    math.floor(-2^63), math.type(math.floor(-2^63)),
    math.floor(2^63 - 1024), math.type(math.floor(2^63 - 1024))
end)
C("floor.inf", function() return math.floor(math.huge), math.ceil(-math.huge) end)
C("floor.nan", function() local x = math.floor(0/0) return x ~= x end)
C("abs", function() return math.abs(-3), math.abs(-3.5), math.abs(math.mininteger), math.abs(-0.0) end)
C("sqrt", function() return math.sqrt(4), math.sqrt(2), math.sqrt(0) end)
C("sqrt.neg", function() local x = math.sqrt(-1) return x ~= x end)
C("trig.zero", function() return math.sin(0), math.cos(0), math.tan(0), math.asin(0), math.acos(1), math.atan(0) end)
C("atan.two", function() return math.atan(1, 1), math.atan(1, 0) end)
C("exp.log", function() return math.exp(0), math.exp(1), math.log(1), math.log(math.exp(1)) end)
C("log.base", function() return math.log(8, 2), math.log(100, 10) end)
C("log.edges", function() return math.log(0), math.log(-1) ~= math.log(-1) end)
C("modf", function() return math.modf(3.7), math.modf(-3.7), math.modf(5), math.modf(math.huge) end)
C("ult", function() return math.ult(0, 1), math.ult(-1, 0), math.ult(0, -1) end)
C("max.empty", function() return math.max() end)
C("min.noargs", function() return math.min() end)
C("fmod.zero", function() return math.fmod(1, 0) end)
C("fmod.integers", function() return math.fmod(math.mininteger, -1) end)
C("tointeger.float.range", function()
  return math.tointeger(2^53), math.tointeger(2^63), math.tointeger(-2^63), math.tointeger(0.5)
end)
C("pow.integer", function() return 2^10, math.type(2^10), 2^0 end)
C("pow.metamethod.absent", function() return (-2)^0.5 ~= (-2)^0.5 end)
