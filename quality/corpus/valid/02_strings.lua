-- Quality corpus: string library, coercion and formatting basics.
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

C("sub.edges", function() return ("abcdef"):sub(2, 4), ("abcdef"):sub(-2), ("abcdef"):sub(0), ("abcdef"):sub(10), ("abcdef"):sub(3, 2) end)
C("byte.char", function() return ("ABC"):byte(), ("ABC"):byte(2), ("ABC"):byte(-1), string.char(65, 0, 255):byte(1, 3) end)
C("byte.range", function() return ("abc"):byte(0), ("abc"):byte(5), ("abc"):byte(3, 1) end)
C("len.embedded.zero", function() return #"a\0b", ("a\0b"):len() end)
C("rep", function() return ("ab"):rep(3), ("ab"):rep(0), ("ab"):rep(2, "-") end)
C("rep.negative", function() return ("ab"):rep(-1) end)
C("reverse", function() return ("abc"):reverse(), (""):reverse() end)
C("upper.lower", function() return ("aBc1"):upper(), ("aBc1"):lower() end)
C("compare.bytes", function() return "a" < "b", "a" < "ab", "Z" < "a", "" < "a" end)
C("concat.chain", function() return ("a" .. 1) == "a1" end)
C("concat.bool", function() return "x" .. true end)
C("format.basic", function() return string.format("%d|%i|%u|%o|%x|%X", 42, -42, -1, 8, 255, 255) end)
C("format.float", function() return string.format("%f|%.2f|%e|%g|%G", 1.5, 1.005, 1234.5, 0.0001, 1e20) end)
C("format.s", function() return string.format("[%5s][%-5s][%.2s]", "ab", "ab", "abc") end)
C("format.s.zero", function() return string.format("%q", string.format("%s", "a\0b")) end)
C("format.s.width.zero", function() return string.format("%5s", "a\0b") end)
C("format.c", function() return string.format("%c%c", 65, 0):byte(1, 2) end)
C("format.c.range", function() return string.format("%c", 256) end)
C("format.q", function() return string.format("%q", "a\nb\0c\"d"), string.format("%q", 1.5), string.format("%q", math.mininteger) end)
C("format.bad", function() return string.format("%d", "x") end)
C("format.percent", function() return string.format("100%%") end)
C("find.plain", function() return ("a.b"):find(".", 1, true), ("a.b"):find(".", 1, false) end)
C("find.init", function() return ("abcabc"):find("a", -2), ("abc"):find("", 4) end)
C("match.basic", function() return ("hello world"):match("(%w+) (%w+)") end)
C("gsub.basic", function() return ("hello"):gsub("l", "L"), ("hello"):gsub("l", "L", 1) end)
C("gsub.table", function() return ("$a $b"):gsub("%$(%w+)", { a = "A", b = false }) end)
C("gsub.func", function() return ("abc"):gsub("%a", function(c) return c:upper() end) end)
C("gsub.zero", function() return ("abc"):gsub("", "-") end)
C("gmatch.empty", function()
  local out = {}
  for m in ("ab"):gmatch("a*") do out[#out + 1] = "[" .. m .. "]" end
  return table.concat(out)
end)
C("tostring.types", function() return tostring(nil), tostring(true), tostring(12), tostring(1.0) end)
C("tonumber.roundtrip", function()
  local vals = { "0", "1", "-1", "1.5", "0.1", "1e300", "0x10" }
  local out = {}
  for _, s in ipairs(vals) do out[#out + 1] = tostring(tonumber(s)) end
  return table.concat(out, "|")
end)
C("string.metatable", function() return type(getmetatable("")), getmetatable("").__index == string end)
C("string.byte.multi", function() return select("#", ("abc"):byte(1, -1)) end)
