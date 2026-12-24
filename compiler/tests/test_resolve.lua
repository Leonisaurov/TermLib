local H = require("harness")
local parser = require("luanc.frontend.parser")
local ast = require("luanc.frontend.ast")
local resolver = require("luanc.semantic.resolve")

local function resolve(src)
  local chunk = parser.parse(src, "test.lua")
  local res = resolver.resolve(chunk, "test.lua")
  return res, chunk
end

local function names(chunk, name)
  local out = {}
  ast.walk(chunk, function(n)
    if n.kind == "Name" and n.name == name then out[#out + 1] = n end
  end)
  table.sort(out, function(a, b) return (a.line or 0) * 1000 + (a.col or 0) < (b.line or 0) * 1000 + (b.col or 0) end)
  return out
end

H.test("resolve: local binding", function()
  local _, chunk = resolve("local x = 1\nreturn x")
  local spec = chunk.block.stats[1].names[1]
  local x = names(chunk, "x")
  H.eq(#x, 1)
  H.eq(x[1].binding.kind, "local")
  H.eq(x[1].binding.decl, spec.decl)
  H.eq(spec.decl.slot, 1) -- slot 0 is the implicit _ENV
end)

H.test("resolve: globals are _ENV indexes", function()
  local _, chunk = resolve("print(x)")
  local p, x = names(chunk, "print")[1], names(chunk, "x")[1]
  H.eq(p.binding.kind, "global")
  H.eq(p.binding.name, "print")
  H.eq(x.binding.kind, "global")
  H.eq(p.binding.env.kind, "local")
  H.eq(p.binding.env.decl.is_env, true)
end)

H.test("resolve: _ENV is an ordinary local", function()
  local _, chunk = resolve("local _ENV = {}\nx = 1")
  local x = names(chunk, "x")[1]
  H.eq(x.binding.kind, "global")
  H.eq(x.binding.env.kind, "local")
  H.eq(x.binding.env.decl.is_env, nil)
  H.eq(x.binding.env.decl.attrib, nil)
end)

H.test("resolve: upvalue capture", function()
  local _, chunk = resolve("local x = 1\nlocal f = function() return x end")
  local spec = chunk.block.stats[1].names[1]
  local x = names(chunk, "x")
  H.eq(#x, 1)
  H.eq(x[1].binding.kind, "upval")
  H.eq(x[1].binding.index, 1)
  H.eq(spec.decl.captured, true)
  local fnode = nil
  ast.walk(chunk, function(n) if n.kind == "Function" then fnode = n end end)
  H.eq(#fnode.info.upvalues, 1)
  H.eq(fnode.info.upvalues[1].name, "x")
  H.eq(fnode.info.upvalues[1].from.kind, "local")
end)

H.test("resolve: three-level upvalue chain", function()
  local _, chunk = resolve([[
    local a = 1
    local f = function()
      local g = function()
        return a
      end
      return g
    end
  ]])
  local a = names(chunk, "a")
  H.eq(#a, 1)
  H.eq(a[1].binding.kind, "upval")
  H.eq(a[1].binding.index, 1)
  local fns = {}
  ast.walk(chunk, function(n) if n.kind == "Function" then fns[#fns + 1] = n.info end end)
  H.eq(#fns, 2)
  -- outer function: upvalue from the chunk local
  H.eq(fns[1].upvalues[1].from.kind, "local")
  -- inner function: upvalue from the outer function's upvalue
  H.eq(fns[2].upvalues[1].from.kind, "upval")
  H.eq(fns[2].upvalues[1].from.index, 1)
end)

H.test("resolve: shared upvalue is deduplicated", function()
  local _, chunk = resolve([[
    local x = 1
    local f = function() return x + x end
  ]])
  local fnode
  ast.walk(chunk, function(n) if n.kind == "Function" then fnode = n end end)
  H.eq(#fnode.info.upvalues, 1)
end)

H.test("resolve: shadowing", function()
  local _, chunk = resolve([[
    local x = 1
    do local x = 2; y = x end
    z = x
  ]])
  local x = names(chunk, "x")
  H.eq(#x, 2)
  H.ok(x[1].binding.decl ~= x[2].binding.decl)
  H.eq(x[1].binding.decl, chunk.block.stats[2].block.stats[1].names[1].decl)
end)

H.test("resolve: local x = x reads the outer one", function()
  local _, chunk = resolve("local x = x")
  local x = names(chunk, "x")
  H.eq(#x, 1)
  H.eq(x[1].binding.kind, "global") -- RHS resolved before the declaration
end)

H.test("resolve: repeat condition sees body locals", function()
  local _, chunk = resolve("repeat local x = 1 until x")
  local x = names(chunk, "x")
  H.eq(#x, 1)
  H.eq(x[1].binding.kind, "local")
end)

H.test("resolve: const and close rules", function()
  H.fails(function() resolve("local x <const> = 1; x = 2") end, "assign to const")
  H.fails(function() resolve("local foo <const> = 10; function foo() end") end, "assign to const")
  resolve("local t <const> = {}; function t.x() end")  -- a field of a const table is assignable
  -- The reference allows one <close> in any position of the list, with or
  -- without a value (nil closes nothing); only a second one is rejected.
  H.fails(function() resolve("local a <close>, b <close> = f(), g()") end, "multiple to%-be%-closed")
  resolve("local a <close>, b = f()")
  resolve("local a <close>")
  resolve("local a <close> = f()")
end)

H.test("resolve: vararg scope", function()
  resolve("print(...)")
  resolve("local f = function(...) return ... end")
  H.fails(function() resolve("local f = function() return ... end") end, "outside a vararg function")
end)

H.test("resolve: break scope", function()
  H.fails(function() resolve("break") end, "break outside a loop")
  H.fails(function() resolve("while true do local f = function() break end end") end, "break outside a loop")
  resolve("while true do break end")
  resolve("for i = 1, 2 do repeat break until true end")
end)

H.test("resolve: local limit", function()
  local src = {}
  for i = 1, 201 do src[i] = "local v" .. i .. " = 1" end
  H.fails(function() resolve(table.concat(src, "\n")) end, "too many local variables")
  src = {}
  for i = 1, 200 do src[i] = "local v" .. i .. " = 1" end
  resolve(table.concat(src, "\n"))
  -- leaving a block frees active slots
  resolve("do " .. table.concat(src, "\n") .. " end\ndo " .. table.concat(src, "\n") .. " end")
end)

H.test("resolve: function records", function()
  local res = resolve("function f(a, b) local c = a + b return c end")
  local fn = res.functions[2]
  H.eq(fn.ast.kind, "Function")
  H.eq(#fn.params, 2)
  H.eq(fn.params[1].slot, 0)
  H.eq(fn.params[2].slot, 1)
  H.eq(fn.locals[3].slot, 2)
  H.eq(#fn.children, 0)
end)

H.test("resolve: a closed scope gives its slots back", function()
  local _, chunk = resolve("do local a = 1 end\ndo local b = 2 end")
  local a = chunk.block.stats[1].block.stats[1].names[1].decl
  local b = chunk.block.stats[2].block.stats[1].names[1].decl
  H.eq(a.slot, b.slot)
  -- Parameters keep their slots while the body reuses freed ones.
  local _, fchunk = resolve("local function f(p) do local q = 1 end local r = 2 end")
  local f = fchunk.block.stats[1].func.body.stats
  H.eq(f[1].block.stats[1].names[1].decl.slot, f[2].names[1].decl.slot)
end)
