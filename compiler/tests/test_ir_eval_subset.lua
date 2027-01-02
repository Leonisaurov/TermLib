local H = require("harness")
local parser = require("luanc.frontend.parser")
local resolver = require("luanc.semantic.resolve")
local lower = require("luanc.ir.lower")
local eval = require("luanc.ir.eval_subset")

local function compile_subset(source)
  local ast = parser.parse(source, "=ir-eval-subset")
  return lower.lower(resolver.resolve(ast, "=ir-eval-subset"), { source = "=ir-eval-subset" })
end

local function load_with_env(source, chunkname, env)
  -- Lua 5.1 (including LuaJIT) only accepts a reader function in load();
  -- use its string loader and then apply the environment explicitly.
  if _VERSION == "Lua 5.1" then
    local chunk, err = loadstring(source, chunkname)
    if chunk and setfenv then setfenv(chunk, env) end
    return chunk, err
  end
  return load(source, chunkname, "t", env)
end

H.test("IR evaluator runs arithmetic, branches and per-call environments", function()
  local source = "ANSWER = VALUE + 1; if VALUE < 4 then return ANSWER * 3 else return 7 end"
  local program = compile_subset(source)
  local env1, env2 = { VALUE = 2 }, { VALUE = 5 }
  local got1, got2 = eval.run(program, env1), eval.run(program, env2)
  local ref1 = assert(load_with_env(source, "=ir-eval-subset", env1))()
  local ref2 = assert(load_with_env(source, "=ir-eval-subset", env2))()
  H.eq(got1, ref1)
  H.eq(got2, ref2)
  H.eq(got1, 9)
  H.eq(got2, 7)
  H.eq(env1.ANSWER, 3)
  H.eq(env2.ANSWER, 6)
end)

H.test("IR evaluator rejects unsupported calls explicitly", function()
  local program = compile_subset("return print('not supported')")
  local ok, err = pcall(eval.run, program, {})
  H.eq(ok, false)
  H.eq(type(err), "string")
  H.eq(err:find("does not support TAILCALL", 1, true) ~= nil, true)
end)
