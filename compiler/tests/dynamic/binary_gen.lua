-- PUC Lua 5.4 binary-chunk fixture generator.  Writes length-prefixed
-- string.dump() blobs used by dynamic/binary.lua under both the reference
-- interpreter and the Native Dynamic host.  Run with PUC Lua 5.4:
--   lua5.4 compiler/tests/dynamic/binary_gen.lua <output-file>
local out = assert(arg[1])
local fixtures = {}
local function add(name, fn, strip)
  fixtures[#fixtures + 1] = { name = name, data = string.dump(fn, strip) }
end

add("constants", function()
  return 42, 3.5, -7, "hi", true, false, nil
end)
add("closure", function(a)
  local n = 0
  local function inc(k) n = n + k; return n end
  return inc(a), inc(1), inc(2)
end)
add("env", function() return X + Y end)
add("vararg", function(...)
  local t = { ... }
  return select("#", ...), t[1], t[#t]
end)
add("nested", function()
  local x = 10
  local function f(a)
    return function(b) x = x + a + b; return x end
  end
  return f(1)(2), f(3)(4)
end)
add("table", function()
  local t = { a = 2, [3] = 4, 10, 20 }
  local s = 0
  for i = 1, #t do s = s + t[i] end
  return t.a + t[3] + s
end)
add("strip", function(a, b) return a * b end, true)
add("error", function(x)
  if x < 0 then error("neg" .. x) end
  return x * 2
end)
add("upvalue", function()
  local x = 5
  return function(d) x = x + d; return x end
end)

local f = assert(io.open(out, "wb"))
for _, r in ipairs(fixtures) do
  assert(#r.data < 2 ^ 32 - 1)
  f:write(string.pack("<I4", #r.data), r.data)
end
f:write(string.pack("<I4", 0))
f:close()
