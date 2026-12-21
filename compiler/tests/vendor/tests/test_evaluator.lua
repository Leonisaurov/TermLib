-- Functional contract of luamake/evaluator.lua, reusable by the LuaNC agent:
-- serialized data (cache, lockfile, index, install results) is loaded in an
-- empty environment and can never call a global, while user build scripts
-- keep their sandbox environment and stay executable by design.
local t = require("harness")
local util = require("luamake.util")
local evaluator = require("luamake.evaluator")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function temp(name)
  local dir = util.join(ROOT, "build/tests/evaluator/run-" .. RUN_ID .. "/" .. name)
  util.remove_all(dir, ROOT)
  util.mkdir_p(dir)
  return dir
end

t.describe("evaluator: data vs scripts", function()
  t.it("loads a table literal as data", function()
    local value = evaluator.load_data("return { a = 1, b = 'two' }", "@test")
    t.eq(value.a, 1)
    t.eq(value.b, "two")
  end)

  t.it("gives data no access to any library or global", function()
    local dir = temp("hostile")
    local marker = util.join(dir, "ran")
    local value = evaluator.load_data(
      "return { x = os.execute('touch " .. marker .. "') }", "@hostile")
    t.eq(value, nil)
    t.not_ok(util.exists(marker), "the data chunk executed code")
    t.eq(evaluator.load_data("return { x = tostring(1) }"), nil,
      "a global function is not reachable")
  end)

  t.it("rejects non-table results, syntax errors and empty input", function()
    t.eq(evaluator.load_data("return 42"), nil)
    t.eq(evaluator.load_data("return function() end"), nil)
    t.eq(evaluator.load_data("this is not lua"), nil)
    t.eq(evaluator.load_data(nil), nil)
  end)

  t.it("loads a user script into its sandbox environment", function()
    local dir = temp("script")
    local path = util.join(dir, "script.lua")
    util.write_file(path, "return allowed(), forbidden")
    local env = { allowed = function() return "ok" end }
    local chunk = assert(evaluator.load_script(path, env))
    local allowed, forbidden = chunk()
    t.eq(allowed, "ok", "the sandbox function is visible")
    t.eq(forbidden, nil, "the host globals are not")
  end)

  t.it("checks syntax without running the file", function()
    local dir = temp("check")
    local good = util.join(dir, "good.lua")
    local bad = util.join(dir, "bad.lua")
    local runs = util.join(dir, "runs.lua")
    local effect = util.join(dir, "effect")
    util.write_file(good, "return 1")
    util.write_file(bad, "return (")
    util.write_file(runs, "local f = io.open(" .. string.format("%q", effect) .. ", 'w')\n"
      .. "if f then f:close() end")
    t.ok(evaluator.check(good))
    t.eq(evaluator.check(bad), nil)
    t.ok(evaluator.check(runs))
    t.not_ok(util.exists(effect), "check executed the file")
  end)
end)
