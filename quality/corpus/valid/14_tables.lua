-- Quality corpus: table library and basic table semantics.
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
local function sortedkeys(t)
  local ks = {}
  for k in pairs(t) do ks[#ks + 1] = tostring(k) end
  table.sort(ks)
  return table.concat(ks, ",")
end

C("insert.pos", function()
  local t = { "a", "b" }
  table.insert(t, 2, "x")
  table.insert(t, "z")
  return table.concat(t, ",")
end)
C("insert.bounds", function()
  local t = { 1 }
  local ok = pcall(table.insert, t, 5, 9)
  return ok, #t
end)
C("remove", function()
  local t = { "a", "b", "c" }
  local r1 = table.remove(t, 1)
  local r2 = table.remove(t)
  local r3 = table.remove(t)
  local r4 = table.remove(t)
  return r1, r2, r3, r4, #t
end)
C("concat", function()
  return table.concat({ 1, 2, 3 }), table.concat({ "a", "b" }, "-"),
    table.concat({ "a", "b", "c" }, ",", 2, 3), table.concat({})
end)
C("concat.bad", function() return table.concat({ 1, {}, 3 }) end)
C("sort.default", function()
  local t = { 3, 1, 2, "a" }
  local ok = pcall(table.sort, t)
  table.sort(t, function(a, b) return tostring(a) < tostring(b) end)
  return ok, table.concat(t, ",")
end)
C("sort.mixed.error", function()
  local t = { 1, "a" }
  local ok = pcall(table.sort, t)
  return ok
end)
C("sort.comparator.error", function()
  local t = { 1, 2, 3 }
  return pcall(table.sort, t, function() error("cmp", 0) end)
end)
C("sort.custom", function()
  local t = { { k = 2 }, { k = 1 }, { k = 3 } }
  table.sort(t, function(a, b) return a.k > b.k end)
  return t[1].k, t[2].k, t[3].k
end)
C("move", function()
  local t = { 1, 2, 3, 4, 5 }
  table.move(t, 2, 4, 1)
  return table.concat(t, ",")
end)
C("move.overlap.back", function()
  local t = { 1, 2, 3, 4, 5 }
  table.move(t, 1, 3, 3)
  return table.concat(t, ",")
end)
C("move.to.other", function()
  local dst = {}
  table.move({ "x", "y" }, 1, 2, 2, dst)
  return dst[2], dst[3]
end)
C("unpack.neg.range", function() return table.unpack({ 1, 2, 3 }, 2, 2) end)
C("unpack.empty", function() return select("#", table.unpack({})) end)
C("rawlen", function()
  local t = setmetatable({ 1, 2, 3 }, { __len = function() return 99 end })
  return #t, rawlen(t), rawlen("abc")
end)
C("next.delete.current", function()
  local t = { a = 1, b = 2, c = 3 }
  local seen = {}
  for k in pairs(t) do
    seen[#seen + 1] = k
    t[k] = nil
  end
  table.sort(seen)
  return table.concat(seen, ","), next(t)
end)
C("next.invalid.key", function() return next({}, "nope") end)
C("ipairs.stops", function()
  local t = { 1, 2, nil, 4 }
  local n = 0
  for _ in ipairs(t) do n = n + 1 end
  return n
end)
C("ipairs.metamethod", function()
  local t = setmetatable({}, { __index = function(_, i) if i <= 3 then return i * 10 end end })
  local out = {}
  for i, v in ipairs(t) do out[#out + 1] = i .. "=" .. v end
  return table.concat(out, ",")
end)
C("pairs.keys.sorted", function()
  local t = { z = 1, a = 2, [3] = 3 }
  return sortedkeys(t)
end)
C("constructor.holes", function()
  local t = { 1, nil, 3, x = 4 }
  return t[1], t[2], t[3], t.x
end)
C("constructor.last.expand", function()
  local function f() return 1, 2, 3 end
  local t = { f() }
  return #t, t[3]
end)
C("rawset.returns", function()
  local t = {}
  local r = rawset(t, "k", 1)
  return rawequal(r, t), rawget(t, "k")
end)
