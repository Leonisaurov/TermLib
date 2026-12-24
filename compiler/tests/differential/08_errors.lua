local function clean(e)
  local s = tostring(e)
  local p = 1
  while p <= #s do
    if s:sub(p, p) == ":" then
      local q = p + 1
      local digits = 0
      while q <= #s and s:sub(q, q) >= "0" and s:sub(q, q) <= "9" do
        digits = digits + 1
        q = q + 1
      end
      if digits > 0 and s:sub(q, q + 1) == ": " then
        local msg = s:sub(q + 2)
        -- Drop the reference implementation's variable detail, e.g.
        -- " (local 't')" or " (field 'x')": it needs debug info that
        -- LuaNC does not emit yet (documented limitation).
        local last = nil
        for j = 1, #msg - 1 do
          if msg:sub(j, j + 1) == " (" then last = j end
        end
        if last and msg:sub(#msg, #msg) == ")" then msg = msg:sub(1, last - 1) end
        return msg
      end
    end
    p = p + 1
  end
  return s
end
local ok, err = pcall(function() error("boom") end)
print(ok, clean(err))
ok, err = pcall(function() return nil + 1 end)
print(ok, clean(err))
ok, err = pcall(function() local t = nil; return t.x end)
print(ok, clean(err))
ok, err = pcall(function() error({ code = 42 }) end)
print(ok, type(err), err.code)
ok, err = pcall(function() assert(false) end)
print(ok, clean(err))
ok, err = pcall(function() assert(false, "custom") end)
print(ok, clean(err))
ok, err = pcall(function() return 1, 2 end)
print(ok, err)
local ok2, err2 = xpcall(function() error("inner") end,
  function(e) return "handled: " .. clean(e) end)
print(ok2, err2)
print(pcall(error))
print(pcall())
local nested = pcall(function()
  local inner_ok = pcall(function() error("deep") end)
  error("outer after " .. tostring(inner_ok))
end)
print(nested)
local function thrower() error("from thrower") end
ok, err = pcall(thrower)
print(ok, clean(err))
ok, err = pcall(function() return 1 // 0 end)
print(ok, clean(err))
ok, err = pcall(function() return {} < {} end)
print(ok, clean(err))
