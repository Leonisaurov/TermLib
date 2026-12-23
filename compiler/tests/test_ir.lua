local H = require("harness")
local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local verify = require("luanc.ir.verify")
local dump = require("luanc.ir.dump")

local function compile(src)
  local chunk = parser.parse(src, "test.lua")
  local resolved = resolver.resolve(chunk, "test.lua")
  local lowered = lower.lower(resolved, { source = "test.lua" })
  verify.verify_all(lowered)
  return lowered
end

H.test("ir: arithmetic and control flow", function()
  local irv = compile([[
    local function fib(n)
      if n < 2 then return n end
      return fib(n - 1) + fib(n - 2)
    end
    local t = {}
    local i = 0
    while i < 10 do
      i = i + 1
      t[i] = fib(i)
    end
    for k, v in ipairs(t) do print(k, v) end
    for i = 1, 3 do t[i] = 0 end
  ]])
  H.eq(#irv.functions, 2) -- main + fib
  H.ok(irv.functions[1].nslots > 0, "slots")
  H.ok(#irv.functions[2].blocks >= 3, "fib has branches")
  H.ok(dump.dump(irv):find("FORPREP", 1, true), "numeric/generic loop present")
end)

H.test("ir: constants are deduplicated", function()
  local irv = compile("print(1); print(1); print('x'); print('x')")
  local nint, nstr = 0, 0
  for _, c in ipairs(irv.functions[1].consts) do
    if c.kind == "int" then nint = nint + 1 end
    if c.kind == "str" and c.value == "x" then nstr = nstr + 1 end
  end
  H.eq(nint, 1)
  H.eq(nstr, 1)
end)

H.test("ir: local live ranges follow scopes, not slots", function()
  local irv = compile([[
    local function f(c)
      if c then
        local x = nil
        return x + 1
      else
        local z = 1
        return z
      end
    end
  ]])
  local ranges = irv.functions[2].local_ranges
  local byname = {}
  for _, rg in ipairs(ranges) do byname[rg.name] = rg end
  H.ok(byname.x and byname.z, "both locals recorded")
  H.eq(byname.x.slot, byname.z.slot)          -- the slot is reused
  H.ok(byname.x.end_seq <= byname.z.start_seq) -- and the ranges do not overlap
  for _, rg in ipairs(ranges) do
    H.ok(rg.start_seq < rg.end_seq, "non-empty range")
  end
end)

H.test("ir: closures capture cells", function()
  local irv = compile("local x = 1\nlocal f = function() return x end\nreturn f")
  local main = irv.functions[1]
  H.eq(main.has_cells, true)
  H.eq(#main.upvalues, 0)
  local child = irv.functions[2]
  H.eq(#child.upvalues, 1)
  H.eq(child.upvalues[1].from_local, 1)
end)

H.test("ir: multiple results and top tracking", function()
  local irv = compile("local a, b = f()\nprint(g(1, h()))\nreturn a, b")
  H.eq(irv.functions[1].needs_top, true)
end)

H.test("ir: goto forward and backward", function()
  compile([[
    local i = 0
    ::again::
    i = i + 1
    if i < 3 then goto again end
    goto done
    i = 100
    ::done::
    return i
  ]])
end)

H.test("ir: label errors", function()
  H.fails(function() compile("goto nowhere") end, "no visible label")
  H.fails(function() compile("::a:: ::a::") end, "already defined")
  H.fails(function() compile("goto L local x = 1 ::L:: print(x)") end, "jumps into the scope")
  -- a label at the end of a block is outside the scope of its locals
  compile("do goto L local x = 1 ::L:: end")
  -- backward jump out of a local scope is fine
  compile("do local x = 1 ::L:: x = x + 1 if x < 3 then goto L end end")
  -- a label is visible to the whole function, so it cannot be repeated in
  -- a nested block (the reference searches every active label)
  H.fails(function() compile("::l1:: do ::l1:: end") end, "already defined")
  compile("do ::l1:: end ::l1::")
  -- a pending goto leaving a block drops that block's locals, and a label
  -- before `until` still has the body's locals in scope
  H.fails(function() compile("do local bb goto L end local aa ::L:: print(aa)") end, "jumps into the scope")
  H.fails(function() compile("repeat goto cont local xuxu = 10 ::cont:: until true") end, "jumps into the scope")
  H.fails(function() compile("repeat if x then goto cont end local xuxu = 10 ::cont:: until xuxu < x") end, "jumps into the scope")
end)

H.test("ir: verifier catches broken IR", function()
  local irv = compile("return 1")
  local fn = irv.functions[1]
  fn.blocks[1].instrs[1].dst = 999
  local errors = verify.check(fn)
  H.ok(#errors > 0, "expected slot error")
end)

H.test("ir: varargs and method calls", function()
  local irv = compile([[
    local function f(...)
      local t = { ... }
      return #t
    end
    local obj = { m = function(self, a) return a end }
    return f(1, 2), obj:m(3)
  ]])
  H.eq(#irv.functions, 3)
  H.eq(irv.functions[2].is_vararg, true)
  H.ok(dump.dump(irv):find("VARARG", 1, true), "VARARG present")
end)

H.test("ir: dump is deterministic and readable", function()
  local a = dump.dump(compile("local x = 1 + 2\nreturn x"))
  local b = dump.dump(compile("local x = 1 + 2\nreturn x"))
  H.eq(a, b)
  H.ok(a:find("function F0", 1, true), "header")
  H.ok(a:find("ADD", 1, true), "op")
  H.ok(a:find("RETURN", 1, true), "return")
end)
