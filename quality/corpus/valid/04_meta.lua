-- Quality corpus: metatables and metamethods.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  if type(v) == "function" then return "<function>" end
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

C("index.table", function()
  local t = setmetatable({}, { __index = { a = 1 } })
  return t.a, t.b
end)
C("index.function", function()
  local calls = 0
  local t = setmetatable({}, { __index = function(tbl, k) calls = calls + 1; return k .. "!" end })
  return t.x, t.y, calls
end)
C("index.chain", function()
  local a = { a = 1 }
  local b = setmetatable({ b = 2 }, { __index = a })
  local c = setmetatable({ c = 3 }, { __index = b })
  return c.a, c.b, c.c, c.d
end)
C("newindex.table", function()
  local sink = {}
  local t = setmetatable({}, { __newindex = sink })
  t.x = 1
  return sink.x, rawget(t, "x")
end)
C("newindex.function", function()
  local seen = {}
  local t = setmetatable({}, { __newindex = function(tbl, k, v) seen[#seen + 1] = k .. "=" .. v end })
  t.a = 1
  rawset(t, "b", 2)
  t.c = 3
  return table.concat(seen, ","), rawget(t, "b")
end)
C("raw", function()
  local mt = { __index = function() return "meta" end }
  local t = setmetatable({ k = 1 }, mt)
  return rawget(t, "k"), rawget(t, "z"), t.z, rawequal(t, t), rawlen({ 1, 2 }), rawlen("abc")
end)
C("arith.metamethods", function()
  local mt = {}
  for _, name in ipairs({ "add", "sub", "mul", "div", "mod", "pow", "idiv", "band", "bor", "bxor", "shl", "shr" }) do
    mt["__" .. name] = function(a, b) return name end
  end
  mt.__unm = function() return "unm" end
  mt.__bnot = function() return "bnot" end
  local t = setmetatable({}, mt)
  return t + 1, 1 - t, t * t, t / 2, t % 2, t ^ 2, t // 2, t & 1, t | 1, t ~ 1, t << 1, t >> 1, -t, ~t
end)
C("arith.number.metatable", function()
  local mt = { __add = function(a, b) return "num+obj" end }
  local t = setmetatable({}, mt)
  return 1 + t
end)
C("concat", function()
  local t = setmetatable({}, { __concat = function(a, b) return "cat" end })
  return t .. "x", "x" .. t, t .. t, 1 .. t
end)
C("len", function()
  local t = setmetatable({ 1, 2 }, { __len = function() return 42 end })
  return #t, rawlen(t)
end)
C("eq.same.mm", function()
  local mt = { __eq = function() return true end }
  local a, b = setmetatable({}, mt), setmetatable({}, mt)
  return a == b, a == a, a ~= b
end)
C("eq.different.mm", function()
  local a = setmetatable({}, { __eq = function() return true end })
  local b = setmetatable({}, { __eq = function() return true end })
  return a == b
end)
C("lt.le", function()
  local mt = {
    __lt = function(a, b) return a.v < b.v end,
    __le = function(a, b) return a.v <= b.v end,
  }
  local x, y = setmetatable({ v = 1 }, mt), setmetatable({ v = 2 }, mt)
  return x < y, x <= y, y < x, y <= x
end)
C("le.fallback", function()
  local mt = { __lt = function(a, b) return a.v < b.v end }
  local x, y = setmetatable({ v = 1 }, mt), setmetatable({ v = 2 }, mt)
  return x <= y, y <= x
end)
C("lt.mixed.error", function() return setmetatable({}, {}) < 1 end)
C("call", function()
  local t = setmetatable({}, { __call = function(self, a, b) return a + b, self end })
  local r, s = t(2, 3)
  return r, rawequal(s, t)
end)
C("call.chain", function()
  local inner = setmetatable({}, { __call = function() return "chained" end })
  local outer = setmetatable({}, { __call = inner })
  return outer()
end)
C("tostring.mm", function()
  local t = setmetatable({}, { __tostring = function() return "custom" end })
  return tostring(t)
end)
C("tostring.name", function()
  local t = setmetatable({}, { __name = "MyType" })
  local s = tostring(t)
  return s:match("^MyType: ") ~= nil
end)
C("metatable.protect", function()
  local t = setmetatable({}, { __metatable = "locked" })
  return getmetatable(t)
end)
C("metatable.protect.set", function() return setmetatable(setmetatable({}, { __metatable = 1 }), {}) end)
C("pairs.ignores.pairs", function()
  local t = setmetatable({ a = 1 }, { __pairs = function() return next, { z = 9 }, nil end })
  local keys = {}
  for k in pairs(t) do keys[#keys + 1] = k end
  table.sort(keys)
  return table.concat(keys, ",")
end)
C("index.loop", function()
  local t = {}
  setmetatable(t, { __index = t })
  return t.missing
end)
C("newindex.loop", function()
  local t = {}
  setmetatable(t, { __newindex = t })
  t.x = 1
end)
C("close.mm", function()
  local log = {}
  do
    local a <close> = setmetatable({}, { __close = function() log[#log + 1] = "a" end })
    local b <close> = setmetatable({}, { __close = function(_, err) log[#log + 1] = "b:" .. tostring(err) end })
    log[#log + 1] = "body"
  end
  return table.concat(log, ",")
end)
C("close.on.error", function()
  local log = {}
  local ok, err = pcall(function()
    local a <close> = setmetatable({}, { __close = function(_, e) log[#log + 1] = "a:" .. tostring(e) end })
    local b <close> = setmetatable({}, { __close = function(_, e) log[#log + 1] = "b:" .. tostring(e) end })
    error("boom", 0)
  end)
  return ok, log[1], log[2]
end)
C("close.failing", function()
  local ok, err = pcall(function()
    local a <close> = setmetatable({}, { __close = function() error("close-fail", 0) end })
    error("body-fail", 0)
  end)
  return ok, err
end)
C("close.nonclosable", function()
  local ok = pcall(function() local x <close> = 42 end)
  local ok2 = pcall(function() local x <close> = nil end)
  local ok3 = pcall(function() local x <close> = false end)
  return ok, ok2, ok3
end)
C("gc.mm", function()
  local finalized = false
  do
    local t = setmetatable({}, { __gc = function() finalized = true end })
    t = nil
  end
  collectgarbage(); collectgarbage()
  return finalized
end)
