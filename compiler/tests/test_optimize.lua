-- Second-generation optimizer (-O2): copy propagation and CSE (G3.5).
local H = require("harness")
local driver = require("luanc.driver")

local function ir_at(src, level)
  return driver.compile_string(src, "test.lua", { emit = "ir", optimize = level }).ir
end

local function total(lowered, op)
  local n = 0
  for _, fn in ipairs(lowered.functions) do
    for _, b in ipairs(fn.blocks) do
      for _, ins in ipairs(b.instrs) do if ins.op == op then n = n + 1 end end
    end
  end
  return n
end

local LOOP = "local function f(n) local s = 0 for i = 1, n do s = s + (i + 1) * (i + 1) end return s end return f"

H.test("optimize: -O2 reuses a repeated subexpression", function()
  H.eq(total(ir_at(LOOP, 1), "ADD"), 3, "three additions at -O1")
  H.eq(total(ir_at(LOOP, 2), "ADD"), 2, "the second i+1 is reused at -O2")
end)

H.test("optimize: -O2 propagates copies and reports it", function()
  local lowered = ir_at(LOOP, 2)
  H.ok(lowered.optstats and lowered.optstats.copy > 0, "copy rewrites counted")
  H.ok(lowered.optstats.cse > 0, "CSE reuse counted")
end)

H.test("optimize: -O2 is conservative with unproven types", function()
  -- a+b may run __add, so the two computations are not merged
  local src = "local function f(a, b) return (a + b) * (a + b) end return f"
  H.eq(total(ir_at(src, 1), "ADD"), total(ir_at(src, 2), "ADD"), "no CSE without proven integers")
end)

H.test("optimize: -O2 does not reuse across statements (scrubbed temps)", function()
  local src = [[
    local function f(n)
      local s = 0
      for i = 1, n do
        local x = i + 1
        local y = i + 1
        s = s + x + y
      end
      return s
    end
    return f]]
  H.eq(total(ir_at(src, 1), "ADD"), total(ir_at(src, 2), "ADD"),
    "the temporary of the first statement is scrubbed before the second")
end)

H.test("optimize: -O2 keeps calls", function()
  local src = [[
    local function side() return 1 end
    local function f(a, b)
      local x = a + b
      side()
      local y = a + b
      return x + y
    end
    return f]]
  H.ok(total(ir_at(src, 2), "CALL") >= 1, "calls are kept")
end)

H.test("optimize: --explain reports -O2 transformations", function()
  local explain = require("luanc.analysis.explain")
  local result = driver.compile_string(LOOP, "test.lua", { emit = "ir", optimize = 2 })
  local report = explain.report(result.ir)
  H.ok(report:find("common subexpressions", 1, true) ~= nil, "explain mentions CSE")
end)
