-- Quality corpus: load() resolved statically in strict mode and _ENV.
-- Only the documented resolvable shapes: literal chunk, text mode, the
-- global `load` never rebound, no shadowed _ENV at the call site.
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

C("literal.basic", function() return load("return 1 + 1")() end)
C("literal.vararg", function() return load("return ...")(1, 2, 3) end)
C("literal.env.explicit", function() return load("return x", "c", "t", { x = 5 })() end)
C("literal.env.mutation", function()
  local env = {}
  local f = load("x = 1; return x", "c", "t", env)
  local r = f()
  return r, env.x
end)
C("literal.syntax.error", function()
  local f, msg = load("return 1 +")
  return f, type(msg)
end)
C("literal.mode.binary", function()
  local f, msg = load("return 1", "c", "b")
  return f, type(msg)
end)
C("literal.env.default", function() return load("return _ENV == _G")() end)
C("literal.returns.function", function()
  local f = load("return function(a) return a * 2 end")
  return f()(21)
end)
C("literal.error.inside", function()
  local ok, err = pcall(load("error('inside', 0)"))
  return ok, type(err)
end)
C("literal.long.string", function() return load([[return "long"]])() end)
C("literal.hex", function() return load("return 0x10")() end)
C("literal.const", function() return load("local x <const> = 1; return x")() end)
C("literal.select", function() return load("return select('#', ...)")(9, 8, 7) end)
C("literal.fresh.closures", function()
  local f = load("local n = 0; return function() n = n + 1; return n end")
  local a, b = f(), f()
  return a(), a(), b()
end)
C("env.shadow.direct", function()
  local _ENV = { x = 7 }
  return x
end)
C("env.shadow.func", function()
  local _ENV = { y = 8 }
  local function f() return y end
  return f()
end)
C("env.table.field", function()
  local _ENV = { t = { z = 9 } }
  return t.z
end)
C("load.not.global", function()
  -- documented gap: rebound `load` is not statically resolved (strict error)
  local myload = load
  local f = myload("return 1")
  return f
end)
C("dofile.strict", function() return dofile("nonexistent-file.lua") end)
C("loadfile.strict", function() return loadfile("nonexistent-file.lua") end)
C("string.dump.strict", function() return string.dump(function() end) end)
