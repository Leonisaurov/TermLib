local H = require("harness")
local parser = require("luanc.frontend.parser")
local ast = require("luanc.frontend.ast")
local static_load = require("luanc.semantic.static_load")

local function parse(src)
  return parser.parse(src, "test.lua")
end

local function rewrite(src)
  local chunk = parse(src)
  local n = static_load.rewrite(chunk, { unsafe = static_load.load_reassigned(chunk) })
  return n, chunk
end

H.test("static load: a literal chunk is resolved", function()
  H.eq(rewrite('local f = load("return 1")'), 1)
end)

H.test("static load: name, text mode and env are accepted", function()
  H.eq(rewrite('local f = load("return 1", "=c", "t", {})'), 1)
end)

H.test("static load: assigning the global load disables the rewrite", function()
  local chunk = parse('load = print\nlocal f = load("return 1")')
  H.eq(static_load.load_reassigned(chunk), true)
  H.eq(static_load.rewrite(chunk, { unsafe = true }), 0)
end)

H.test("static load: a field write to load disables the rewrite", function()
  H.eq(static_load.load_reassigned(parse('x.load = print')), true)
  H.eq(static_load.load_reassigned(parse('x["load"] = print')), true)
end)

H.test("static load: a shadowing local disables the rewrite", function()
  H.eq(static_load.load_reassigned(parse('local load = print')), true)
  H.eq(static_load.load_reassigned(parse('for load = 1, 2 do end')), true)
  H.eq(static_load.load_reassigned(parse('local function f(load) end')), true)
end)

H.test("static load: an unrelated local does not disable it", function()
  H.eq(static_load.load_reassigned(parse('local loader = print')), false)
end)

H.test("static load: a non-literal chunk is left alone", function()
  H.eq(rewrite('local s = "return 1"\nlocal f = load(s)'), 0)
end)

H.test("static load: binary-only mode is left alone", function()
  H.eq(rewrite('local f = load("return 1", "c", "b")'), 0)
end)

H.test("static load: shadowed _ENV without an env argument is left alone", function()
  H.eq(rewrite('local function f()\n  local _ENV = {}\n  return load("return 1")\nend'), 0)
end)

H.test("static load: an explicit env works under a shadowed _ENV", function()
  H.eq(rewrite('local function f()\n  local _ENV = {}\n  return load("return 1", "c", "t", {})\nend'), 1)
end)

H.test("static load: shadowing after the call does not affect it", function()
  H.eq(rewrite('local f = load("return 1")\nlocal load = print'), 0,
    "the program rebinds load, so the whole program is conservative")
end)

H.test("static load: nested loads are resolved", function()
  H.eq(rewrite('local f = load("local g = load(\'return 2\') return g()")'), 2)
end)

H.test("static load: the chunk's free names stay globals (QA-025)", function()
  local n, chunk = rewrite('local t = {}\nlocal g = load("t = { replaced = true } return t")')
  H.eq(n, 1)
  local saw_env_index = false
  ast.walk(chunk, function(node)
    if node.kind == "Name" then
      H.eq(node.name, "_ENV", "only _ENV may be named inside the inlined chunk")
    elseif node.kind == "Index" and node.obj and node.obj.kind == "Name"
        and node.obj.name == "_ENV" and node.key and node.key.kind == "String" then
      saw_env_index = true
    end
  end)
  H.eq(saw_env_index, true)
end)

H.test("static load: a chunk local still shadows the free name", function()
  local _, chunk = rewrite('local g = load("local t = 1 t = 2 return t")')
  local names = {}
  ast.walk(chunk, function(node)
    if node.kind == "Name" then names[#names + 1] = node.name end
  end)
  H.eq(table.concat(names, ","), "_ENV,t,t",
    "the chunk's own local t is used, not _ENV.t")
end)

H.test("static load: an invalid chunk becomes a nil-plus-message call", function()
  local n, chunk = rewrite('local f = load("return +")')
  H.eq(n, 1)
  local stat = chunk.block.stats[1]
  H.eq(stat.kind, "Local")
  local call = stat.exprs[1]
  H.eq(call.kind, "Call")
  H.eq(call.callee.kind, "Paren")
end)

return true
