-- Quality corpus: proper tail calls and deep recursion through them.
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

C("tail.recursion.200k", function()
  local function f(n, acc)
    if n == 0 then return acc end
    return f(n - 1, acc + 1)
  end
  return f(200000, 0)
end)
C("mutual.recursion.100k", function()
  local is_even
  local function is_odd(n) if n == 0 then return false end return is_even(n - 1) end
  is_even = function(n) if n == 0 then return true end return is_odd(n - 1) end
  return is_even(100000), is_odd(100000)
end)
C("tail.multi", function()
  local function g() return 1, 2, 3 end
  local function h() return g() end
  return h()
end)
C("tail.method", function()
  local o = { n = 0 }
  function o:step(k) if k == 0 then return self.n end self.n = self.n + k return self:step(k - 1) end
  return o:step(50000)
end)
C("tail.call.metamethod", function()
  local t = setmetatable({}, { __call = function(self, n) if n == 0 then return "done" end return self(n - 1) end })
  return t(50000)
end)
C("tail.error", function()
  local function deep(n) if n == 0 then error("bottom", 0) end return deep(n - 1) end
  local ok, err = pcall(deep, 100000)
  return ok, type(err)
end)
C("tail.coroutine", function()
  local co = coroutine.create(function()
    local function f(n) if n == 0 then coroutine.yield("bottom") return "end" end return f(n - 1) end
    return f(100000)
  end)
  local ok, v = coroutine.resume(co)
  return ok, v, coroutine.status(co)
end)
C("not.tail.parenthesized", function()
  local function f(n) if n == 0 then return 0 end return (f(n - 1)) end
  return f(1000)
end)
C("tail.vararg", function()
  local function sink(...) return select("#", ...) end
  local function relay(...) return sink(...) end
  return relay(1, 2, 3, 4, 5)
end)
