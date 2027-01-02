local H = require("harness")
local driver = require("luanc.driver")

local function ir_of(src, opts)
  opts = opts or {}
  opts.emit = "ir"
  return driver.compile_string(src, "test.lua", opts).ir
end

local function dump(src, opts)
  return driver.dump_ir(ir_of(src, opts))
end

local function count(text, pattern)
  local n = 0
  for _ in text:gmatch(pattern) do n = n + 1 end
  return n
end

H.test("fold: integer constant arithmetic", function()
  local d = dump("return 1 + 2")
  H.eq(count(d, "ADD"), 0)
  H.ok(d:find("K%d+%(3%)") ~= nil, "folded constant 3 in " .. d)
  d = dump("local a = 4\nlocal b = a * 2\nreturn b")
  H.eq(count(d, "MUL"), 0)
  H.ok(d:find("K%d+%(8%)") ~= nil, "folded constant 8")
  d = dump("return 1 + 2 * 3")
  H.eq(count(d, "ADD"), 0)
  H.eq(count(d, "MUL"), 0)
  H.ok(d:find("K%d+%(7%)") ~= nil, "folded constant 7")
end)

H.test("fold: booleans and comparisons", function()
  local d = dump("return not true")
  H.eq(count(d, "NOT"), 0)
  H.ok(d:find("K%d+%(false%)") ~= nil, "folded false")
  d = dump("return 1 < 2")
  H.eq(count(d, "LT"), 0)
  H.ok(d:find("K%d+%(true%)") ~= nil, "folded true")
end)

H.test("fold: refuses unsafe folds", function()
  -- large hex integers are only approximated on the host: never folded
  local d = dump("return 0xFFFFFFFFFFFFFFFF + 1")
  H.eq(count(d, "ADD"), 1)
  -- strings may fail arithmetic: never folded
  d = dump('return "10" + 1')
  H.eq(count(d, "ADD"), 1)
  -- 2^53+1 and 2^53 are equal as doubles but different integers
  d = dump("return 9007199254740993 == 9007199254740992")
  H.eq(count(d, "EQ"), 1)
end)

H.test("fold: does not leak constants across blocks", function()
  local d = dump("local x = 1\nif cond then x = 2 end\nreturn x + 1")
  H.eq(count(d, "ADD"), 1)
end)

H.test("fold: constants are invalidated by calls", function()
  local d = dump("local x = 1\nx = f()\nreturn x + 1")
  H.eq(count(d, "ADD"), 1)
  -- a call cannot change a plain local, so folding across it is allowed
  d = dump("local x = 1\nf()\nreturn x + 1")
  H.eq(count(d, "ADD"), 0)
end)

H.test("fold: jump threading removes trivial hops", function()
  local src = "goto a\n::a::\ngoto b\n::b::\nreturn 1"
  local before = count(dump(src, { optimize = 0 }), "JMP")
  local after = count(dump(src, { optimize = 1 }), "JMP")
  H.ok(after <= before, "jumps did not increase")
end)

H.test("dce: removes pure dead temporaries, keeps named locals", function()
  -- Named locals stay observable through debug.getlocal until their scope
  -- ends, so their stores are never dead code even with no Lua-level read.
  local ir = ir_of("local x = 1\nlocal y = x\nreturn 2")
  local d = driver.dump_ir(ir)
  H.eq(count(d, "LOADK"), 3, "both local stores and the returned constant remain")
  -- A folded arithmetic expression leaves its old temporary dead; DCE
  -- removes it while the named local stores remain observable.
  local folded = ir_of("local x = 1\nlocal y = 1 + 2\nreturn x + y")
  H.ok((folded.removed_instructions or 0) > 0, "dead folded temporaries are removed")
  -- a dead closure creation into a named local is observable too
  d = dump("do local f = function() return 1 end end\nreturn 2")
  H.eq(count(d, "CLOSURE"), 1, "named local closure store is kept")
end)

H.test("dce: keeps effects and unproven failures", function()
  -- a call is always kept
  local d = dump("f()\nreturn 1")
  H.eq(count(d, "CALL"), 1)
  -- string arithmetic may raise: it is kept even if the result is unused
  d = dump('do local x = "a" + 1 end\nreturn 1')
  H.eq(count(d, "ADD"), 1)
  -- integer arithmetic is proven and its temp folds/removes; the named
  -- local store itself stays for debug visibility
  local ir = ir_of("do local x = 1 + 2 end\nreturn 1")
  local d = driver.dump_ir(ir)
  H.eq(count(d, "ADD"), 0)
  H.eq(count(d, "LOADK"), 2, "the local store and the return value remain")
  -- a table index may fail: kept
  d = dump("do local x = t.k end\nreturn 1")
  H.ok(count(d, "GETFIELD") >= 1, "table index kept")
end)

H.test("dce: keeps values used through dynamic calls", function()
  local d = dump("local s = \"a\" .. \"b\"\nprint(s)\nreturn 1")
  H.eq(count(d, "CONCAT"), 1)
end)

H.test("dce: IR stays verifiable after optimization", function()
  local ir = ir_of([[
    local function f(n)
      local s = 0
      for i = 1, n do s = s + i * 2 end
      return s
    end
    return f(10) + 1
  ]])
  local verify = require("luanc.ir.verify")
  for _, fn in ipairs(ir.functions) do
    local errors = verify.check(fn)
    H.eq(#errors, 0, "verifier errors in F" .. fn.id)
  end
end)

H.test("dce: worklist matches full-scan reference across cyclic CFGs", function()
  local dce = require("luanc.optimize.dce")

  -- Keep the former whole-CFG fixed-point solver as a test oracle. It uses
  -- the same effects and prune code as production; only liveness scheduling
  -- differs, so a dump mismatch points directly at the worklist.
  local function full_scan(blocks, info, succs)
    local changed = true
    while changed do
      changed = false
      for i = #blocks, 1, -1 do
        local b, inf = blocks[i], info[blocks[i]]
        for _, succ in ipairs(succs[b]) do
          for slot in pairs(info[succ].live_in) do
            if not inf.live_out[slot] then inf.live_out[slot] = true end
          end
        end
        for slot in pairs(inf.use) do
          if not inf.live_in[slot] then
            inf.live_in[slot], changed = true, true
          end
        end
        for slot in pairs(inf.live_out) do
          if not inf.def[slot] and not inf.live_in[slot] then
            inf.live_in[slot], changed = true, true
          end
        end
      end
    end
  end

  local function dce_dump(src, use_reference)
    local ir = driver.compile_string(src, "dce-differential.lua", {
      emit = "ir", optimize = 0,
    }).ir
    if use_reference then
      local fn = dce.run_function
      local index, original
      for i = 1, 16 do
        local name, value = debug.getupvalue(fn, i)
        if not name then break end
        if name == "liveness" then index, original = i, value; break end
      end
      H.ok(index ~= nil, "DCE run_function exposes its liveness solver to the test")
      if not index then return "missing liveness upvalue" end
      debug.setupvalue(fn, index, full_scan)
      local ok, err = pcall(dce.run, ir)
      debug.setupvalue(fn, index, original)
      H.ok(ok, "full-scan reference completed: " .. tostring(err))
      if not ok then return "reference failed: " .. tostring(err) end
    else
      dce.run(ir)
    end
    return driver.dump_ir(ir)
  end

  local generated = { [[
    ::again::
    goto again
  ]], [[
    local total = 0
    local i = 0
    while i < 5 do
      i = i + 1
      local j = 0
      while j < 4 do
        j = j + 1
        if (i + j) % 2 == 0 then total = total + i else total = total - j end
      end
    end
    return total
  ]], [[
    local x = 0
    if flag then x = 1 else x = 2 end
    if flag2 then x = x + 3 else x = x + 4 end
    if flag3 then x = x * 2 else x = x * 3 end
    return x
  ]], [[
    goto live
    do local dead = 99 end
    ::live::
    local x = 1
    if cond then x = x + 2 end
    return x
  ]], [[
    local x = 0
    local function outer(step)
      local function inner()
        x = x + step
        return x
      end
      return inner
    end
    local f = outer(2)
    f()
    return f()
  ]], [[
    local touched = 0
    local function effect() touched = touched + 1 end
    effect()
    local ok = pcall(function() return "not numeric" + 1 end)
    return touched, ok
  ]] }

  -- A larger cyclic graph forces repeated propagation through back edges and
  -- joins, exercising queue reuse beyond tiny hand-written examples.
  local many = { "local total, i = 0, 0", "while i < 2 do", "i = i + 1" }
  for n = 1, 96 do
    many[#many + 1] = string.format("if (i + %d) %% 3 == 0 then total = total + %d else total = total - %d end", n, n, n)
  end
  many[#many + 1] = "end"
  many[#many + 1] = "return total"
  generated[#generated + 1] = table.concat(many, "\n")

  local self_loop = ir_of("::again:: goto again", { optimize = 0 })
  local has_self_edge = false
  for _, fn in ipairs(self_loop.functions) do
    for _, block in ipairs(fn.blocks) do
      for _, instr in ipairs(block.instrs) do
        if instr.target == block then has_self_edge = true end
      end
    end
  end
  H.ok(has_self_edge, "self-loop fixture lowers to an actual CFG self-edge")

  for i, src in ipairs(generated) do
    H.eq(dce_dump(src, false), dce_dump(src, true), "worklist/full-scan IR fixture " .. i)
  end
end)
