-- Quality corpus: string.format details (including %q round-trip shape).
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

C("int.formats", function() return string.format("%d %5d %-5d %05d %+d", 42, 42, 42, 42, 42) end)
C("int.negative.hex", function() return string.format("%x %X %o %u", -1, -1, -1, -1) end)
C("int.min", function() return string.format("%d", math.mininteger) end)
C("float.width.precision", function() return string.format("%10.3f|%-10.3f|%+.1f|%.0f|%.0f", 3.14159, 3.14159, 3.14159, 2.5, 3.5) end)
C("float.g", function() return string.format("%g %g %g %G", 0.0001, 1000000, 123456789, 1e-10) end)
C("float.e", function() return string.format("%e %.2e", 1234.5, 1234.5) end)
C("float.hash", function() return string.format("%#x %#o", 255, 8) end)
C("string.width", function() return string.format("[%10s][%.3s]", "abc", "abcdef") end)
C("string.nul.width", function() return string.format("[%3s]", "a\0b") end)
C("string.nul.precision", function() return string.format("[%.3s]", "a\0b") end)
C("string.number.coerce", function() return string.format("%s %d", 1.5, "7") end)
C("string.bool.error", function() return string.format("%s", true) end)
C("string.nil.error", function() return string.format("%s", nil) end)
C("too.few.args", function() return string.format("%d %d", 1) end)
C("extra.args", function() return string.format("%d", 1, 2, 3) end)
C("percent.invalid", function() return string.format("%y", 1) end)
C("trailing.percent", function() return string.format("abc%") end)
C("q.strings", function()
  return string.format("%q", "plain"), string.format("%q", "tab\there"),
    string.format("%q", "nl\nhere"), string.format("%q", "cr\rhere"),
    string.format("%q", "\0\1\255")
end)
C("q.numbers", function()
  return string.format("%q", 42), string.format("%q", -7), string.format("%q", 1.5),
    string.format("%q", math.maxinteger), string.format("%q", math.mininteger)
end)
C("q.bool.nil", function() return string.format("%q", true), string.format("%q", false), string.format("%q", nil) end)
C("c.zero", function() return string.format("%c", 0):byte() end)
C("c.negative", function() return string.format("%c", -1):byte() end)
C("long.precision", function() return #string.format("%.50f", 1 / 3) end)
