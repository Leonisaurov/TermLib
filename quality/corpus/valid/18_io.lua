-- Quality corpus: io, os and process results. No paths or timestamps are
-- printed; the fixture is created and removed by the program itself.
local fixture = "quality-io-fixture.txt"
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  if type(v) == "userdata" then return "<userdata>" end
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

C("io.type", function() return io.type(io.stdout), io.type(io.stdin), io.type(42) end)
C("io.write.returns", function() return rawequal(io.write(""), io.stdout) end)
C("io.write.order", function()
  io.write("a")
  print("b")
  io.write("c\n")
  return "done"
end)
C("file.roundtrip", function()
  local f = assert(io.open(fixture, "w"))
  local r1 = f:write("line1\n", 42, "\n")
  f:close()
  local g = assert(io.open(fixture, "r"))
  local a = g:read("l")
  local n = g:read("n")
  local rest = g:read("a")
  g:close()
  return rawequal(r1, f), a, n, rest
end)
C("file.lines", function()
  local f = assert(io.open(fixture, "w"))
  f:write("a\nb\nc")
  f:close()
  local out = {}
  for line in io.lines(fixture) do out[#out + 1] = line end
  return table.concat(out, "|")
end)
C("file.lines.formats", function()
  local f = assert(io.open(fixture, "w"))
  f:write("1 2\n3 4\n")
  f:close()
  local out = {}
  for a, b in io.lines(fixture, "n", "n") do out[#out + 1] = a + b end
  return table.concat(out, ",")
end)
C("file.seek", function()
  local f = assert(io.open(fixture, "w+"))
  f:write("abcdef")
  local p1 = f:seek()
  local p2 = f:seek("set", 2)
  local ch = f:read(1)
  local p3 = f:seek("end")
  f:close()
  return p1, p2, ch, p3
end)
C("file.read.formats", function()
  local f = assert(io.open(fixture, "w"))
  f:write("abc 123\nxyz")
  f:close()
  local g = assert(io.open(fixture, "r"))
  local a = g:read(3)
  local b = g:read("n")
  local c = g:read("L")
  local d = g:read("a")
  g:close()
  return a, b, c, d
end)
C("file.read.count", function()
  local g = assert(io.open(fixture, "r"))
  local a = g:read(0)
  local b = g:read(100)
  local c = g:read(1)
  g:close()
  return a, b, c
end)
C("open.missing", function()
  local f, msg = io.open("quality-missing-file.xyz", "r")
  return f, type(msg)
end)
C("remove.rename", function()
  local f = assert(io.open(fixture, "w")); f:write("x"); f:close()
  local ok1 = os.rename(fixture, fixture .. ".2")
  local ok2 = os.remove(fixture .. ".2")
  local ok3, msg = os.remove(fixture .. ".2")
  return ok1, ok2, ok3, type(msg)
end)
C("stdin.eof", function() return io.read() end)
C("os.execute.true", function()
  local r = table.pack(os.execute("true"))
  return r.n, r[1], r[2], r[3]
end)
C("os.execute.false", function()
  local r = table.pack(os.execute("false"))
  return r.n, r[1], r[2], r[3]
end)
C("io.popen", function()
  local p = assert(io.popen("printf hi"))
  local out = p:read("a")
  local r = table.pack(p:close())
  return out, r.n, r[1], r[2], r[3]
end)
C("os.date.utc", function() return os.date("!%Y-%m-%d %H:%M:%S", 1000000000) end)
C("os.date.table", function()
  local t = os.date("!*t", 0)
  return t.year, t.month, t.day, t.hour, t.min, t.sec, t.wday, t.yday, t.isdst
end)
C("os.difftime", function() return os.difftime(100, 40) end)
C("os.getenv", function() return os.getenv("PATH") ~= nil, os.getenv("QUALITY_UNSET_VAR_XYZ") end)
C("os.clock.positive", function() return os.clock() >= 0, math.type(os.clock()) end)
C("os.time.roundtrip", function()
  local t = os.time({ year = 2000, month = 1, day = 1, hour = 12, min = 0, sec = 0 })
  local d = os.date("*t", t)
  return d.year, d.month, d.day, d.hour, d.min, d.sec
end)
