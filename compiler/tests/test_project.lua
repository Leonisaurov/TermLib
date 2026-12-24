local H = require("harness")
local driver = require("luanc.driver")

local function compile(entry, mods, opts)
  opts = opts or {}
  return driver.compile_project(entry, "@main.lua", {
    emit = "ir",
    mode = opts.mode,
    read_module = function(name)
      local m = mods[name]
      if m then return m, "@" .. name .. ".lua" end
      return nil
    end,
  })
end

H.test("project: module graph and id remapping", function()
  local res = compile('local u = require("util")\nreturn u', {
    util = "return function() return 1 end",
  })
  local ir = res.ir
  H.eq(#ir.functions, 3) -- entry + util chunk + inner function
  H.eq(#ir.modules, 1)
  H.eq(ir.modules[1].name, "util")
  H.eq(ir.modules[1].fnid, 1)
  local ids = {}
  for _, fn in ipairs(ir.functions) do ids[fn.id] = true end
  for _, fn in ipairs(ir.functions) do
    for _, block in ipairs(fn.blocks) do
      for _, instr in ipairs(block.instrs) do
        if instr.op == "CLOSURE" then H.ok(ids[instr.fid], "closure target exists") end
      end
    end
  end
end)

H.test("project: transitive modules are included once", function()
  local res = compile('require("a")\nrequire("b")', {
    a = 'require("c")',
    b = 'require("c")',
    c = "return {}",
  })
  H.eq(#res.ir.modules, 3)
end)

H.test("project: strict mode rejects dynamic require", function()
  H.fails(function() compile("require(name)", {}) end, "dynamic require")
  compile("require(name)", {}, { mode = "compat" })
end)

H.test("project: missing module is a diagnostic", function()
  H.fails(function() compile('require("nope")', {}) end, "module 'nope' not found")
end)

H.test("project: a local require is not the global one", function()
  local res = compile([[
    local function require(x) return x end
    return require("not-a-module")
  ]], {})
  H.eq(#res.ir.modules, 0)
end)

H.test("project: one file under two require names is one module", function()
  local src = "return 1"
  local res = driver.compile_project('require("a.b"); require("a/b")', "@main.lua", {
    emit = "ir",
    read_module = function(name)
      if name == "a.b" or name == "a/b" then return src, "@a/b.lua" end
      return nil
    end,
  })
  H.eq(#res.ir.modules, 1)
  H.eq(res.ir.modules[1].name, "a.b")
  H.eq(res.ir.modules[1].aliases[1], "a/b")
end)

H.test("project: one chunk name with different source is ambiguous", function()
  H.fails(function()
    driver.compile_project('require("a.b"); require("a.c")', "@main.lua", {
      emit = "ir",
      read_module = function(name)
        if name == "a.b" then return "return 1", "@a/x.lua" end
        if name == "a.c" then return "return 2", "@a/x.lua" end
        return nil
      end,
    })
  end, "share the chunk name")
end)
