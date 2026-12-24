-- Quality corpus: cases extracted while triaging the official Lua 5.4.9 suite.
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

C("gsub.empty.match", function() return ("a b cd"):gsub(" *", "-") end)
C("gsub.empty.match2", function() return ("abc"):gsub("b*", "-") end)
C("gsub.empty.match3", function() return ("  "):gsub(" *", "x") end)
C("insert.extra.args", function()
  local ok, err = pcall(table.insert, {}, 2, 3, 4)
  return ok, type(err)
end)
C("insert.bad.pos", function()
  local ok = pcall(table.insert, {}, 2)
  return ok
end)
C("unpack.too.many", function()
  local ok = pcall(table.unpack, {}, 0, (1 << 31) - 1)
  return ok
end)
C("sort.invalid.order", function()
  local ok = pcall(table.sort, { 1, 2, 3, 4 }, function() return true end)
  return ok
end)
C("sort.too.big", function()
  local a = setmetatable({}, { __len = function() return math.maxinteger end })
  local ok = pcall(table.sort, a)
  return ok
end)
C("len.not.integer.insert", function()
  local t = setmetatable({}, { __len = function() return "abc" end })
  local ok = pcall(table.insert, t, 1)
  return ok, #t
end)
C("unpack.huge.index", function()
  local a, b = table.unpack({ [100000] = 20 }, 100000, 100000)
  return a, b
end)
