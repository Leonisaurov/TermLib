-- Quality corpus: errors and protected calls.
-- Message *text* is not a contract: position prefixes are normalized to the
-- tail after the last colon and only that tail is compared where useful.
local function fmt(v)
  if type(v) == "string" then return string.format("%q", v) end
  if type(v) == "table" then return "<table>" end
  return tostring(v)
end
local function tail(err)
  if type(err) ~= "string" then return "<" .. type(err) .. ">" end
  local t = err:match("([^:]+)$") or err
  return t:gsub("^%s+", ""):gsub("%s+$", "")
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

C("error.level0", function()
  local ok, e = pcall(error, "plain", 0)
  return ok, e
end)
C("error.default.tail", function()
  local ok, e = pcall(function() error("boom") end)
  return ok, tail(e)
end)
C("error.level2.tail", function()
  local function thrower() error("deep", 2) end
  local function wrapper() thrower() end
  local ok, e = pcall(wrapper)
  return ok, tail(e)
end)
C("error.table.identity", function()
  local obj = { code = 42 }
  local ok, e = pcall(function() error(obj) end)
  return ok, rawequal(e, obj), e.code
end)
C("error.number", function()
  local ok, e = pcall(error, 42)
  return ok, e, type(e)
end)
C("error.nil", function()
  local ok, e = pcall(error)
  return ok, e == nil, type(e)
end)
C("assert.success", function() return assert(1, 2, 3) end)
C("assert.fail.tail", function()
  local ok, e = pcall(function() assert(false) end)
  return ok, tail(e)
end)
C("assert.custom", function()
  local ok, e = pcall(function() assert(nil, "custom message") end)
  return ok, tail(e)
end)
C("assert.table", function()
  local obj = {}
  local ok, e = pcall(function() assert(false, obj) end)
  return ok, rawequal(e, obj)
end)
C("pcall.nonfunction", function()
  local ok, e = pcall(42)
  return ok, type(e)
end)
C("pcall.nil", function()
  local ok, e = pcall(nil)
  return ok, type(e)
end)
C("nested.pcall", function()
  local ok1, ok2, e = pcall(function()
    local inner_ok, inner_e = pcall(function() error("inner", 0) end)
    return inner_ok, inner_e
  end)
  return ok1, ok2, e
end)
C("xpcall.basic", function()
  local ok, v = xpcall(function() error("raw", 0) end, function(e) return "handled:" .. e end)
  return ok, v
end)
C("xpcall.success", function()
  local ok, a, b = xpcall(function() return 1, 2 end, function(e) return e end)
  return ok, a, b
end)
C("xpcall.handler.multi", function()
  local r = table.pack(xpcall(function() error("x", 0) end, function() return "a", "b" end))
  return r.n, r[1], r[2], r[3]
end)
C("error.in.metamethod", function()
  local t = setmetatable({}, { __index = function() error("mm", 0) end })
  local ok, e = pcall(function() return t.x end)
  return ok, e
end)
C("error.in.sort", function()
  local ok = pcall(table.sort, { 2, 1 }, function() error("cmp", 0) end)
  return ok
end)
C("error.in.gsub", function()
  local ok = pcall(string.gsub, "abc", "%a", function() error("g", 0) end)
  return ok
end)
C("error.in.coroutine.preserved", function()
  local co = coroutine.create(function() error({ tag = "obj" }) end)
  local ok, e = coroutine.resume(co)
  return ok, type(e), e.tag
end)
C("error.across.resume", function()
  local co = coroutine.create(function() error("co-err", 0) end)
  local ok, a, b = pcall(coroutine.resume, co)
  return ok, a, type(b)
end)
C("error.select.count", function()
  local r = table.pack(pcall(function() error("x", 0) end))
  return r.n
end)
C("error.after.close", function()
  local log = {}
  local ok = pcall(function()
    local c <close> = setmetatable({}, { __close = function() log[#log + 1] = "closed" end })
    error("after", 0)
  end)
  return ok, log[1]
end)
C("error.string.noncanonical", function()
  local ok, e = pcall(function() error("a:b:c", 0) end)
  return ok, e
end)
