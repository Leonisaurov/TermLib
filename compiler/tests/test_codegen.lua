local H = require("harness")
local driver = require("luanc.driver")
local cemit = require("luanc.backend.c.emit")
local types = require("luanc.analysis.types")
local explain = require("luanc.analysis.explain")

local function lower(src)
  local result = driver.compile_string(src, "test.lua", { emit = "ir" })
  return result.ir
end

local function gen_c(src)
  return cemit.emit(lower(src), {})
end

H.test("codegen: direct operations, no dispatch loop", function()
  local code = gen_c([[
    local function add(a, b) return a + b end
    local t = {1, 2}
    for i = 1, 2 do t[i] = add(t[i], i) end
    return t[1]
  ]])
  H.ok(code:find("lnc_add(S,", 1, true), "direct arithmetic call")
  H.ok(code:find("lnc_forprep", 1, true), "numeric loop")
  H.ok(code:find("lnc_fornext", 1, true), "numeric loop")
  H.ok(code:find("lnc_newtable", 1, true), "table construction")
  H.ok(not code:find("switch (instr", 1, true), "no opcode dispatch")
  H.ok(not code:find("opcode", 1, true), "no opcode table")
end)

H.test("codegen: deterministic output", function()
  local src = "local x = 1 + 2\nreturn x"
  H.eq(gen_c(src), gen_c(src))
end)

H.test("codegen: constants keep their Lua types", function()
  local code = gen_c("print(1, 1.5, 'x', true, nil)")
  H.ok(code:find("lnc_intv(INT64_C(1))", 1, true), "integer constant")
  H.ok(code:find("lnc_numv(1.5)", 1, true), "float constant")
  H.ok(code:find('lnc_newstr(S, "x", 1)', 1, true), "string constant")
  H.ok(code:find("lnc_boolv(1)", 1, true), "boolean constant")
end)

H.test("codegen: hexadecimal and large integers", function()
  local code = gen_c("return 0xFFFFFFFFFFFFFFFF, 9223372036854775807, 1e20")
  H.ok(code:find("UINT64_C(0xFFFFFFFFFFFFFFFF)", 1, true), "wrapping hex")
  H.ok(code:find("INT64_C(9223372036854775807)", 1, true), "max integer")
  H.ok(code:find("1e20", 1, true), "float literal")
end)

H.test("codegen: string escaping is byte exact", function()
  local code = gen_c('return "a\\0b\\255c"')
  H.ok(code:find('"a\\000b\\377c"', 1, true), "escaped bytes: " .. code)
end)

H.test("codegen: closures capture cells and upvalues", function()
  local code = gen_c([[
    local x = 1
    local function f()
      local function g() return x end
      return g
    end
    return f()()
  ]])
  H.ok(code:find("lnc_newupval", 1, true), "cell creation")
  H.ok(code:find("nc->upvals[0] = cells[", 1, true), "local capture")
  H.ok(code:find("nc->upvals[0] = cl->upvals[", 1, true), "parent upvalue capture")
end)

H.test("types: constant and arithmetic inference", function()
  local ir = lower([[
    local a = 1
    local b = 2.5
    local c = a + 1
    local d = b * 2
    local s = "x" .. a
    local e = a == 1
    local t = {}
  ]])
  local fn = ir.functions[1]
  local bytype = {}
  for _, ty in pairs(fn.slottypes) do bytype[ty] = (bytype[ty] or 0) + 1 end
  H.ok((bytype.int or 0) >= 1, "integer slots")
  H.ok((bytype.num or 0) >= 1, "float slots")
  H.ok((bytype.str or 0) >= 1, "string slots")
  H.ok((bytype.bool or 0) >= 1, "boolean slots")
  H.ok((bytype.table or 0) >= 1, "table slots")
end)

H.test("explain: reports dynamic slots and strict concerns", function()
  local ir = lower("local f = load\nreturn f('return 1')")
  types.analyze(ir)
  local report = explain.report(ir)
  H.ok(report:find("LuaNC --explain", 1, true) ~= nil, "header")
  H.ok(report:find("strict-mode concerns", 1, true) ~= nil, "loader concern")
end)
