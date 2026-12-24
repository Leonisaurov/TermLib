-- Tests for the LOVE Native contract front-end: discovery, manifest,
-- engine/SDK detection, the module graph and the plan. Nothing here builds an
-- engine or runs a game; that belongs to the Interop tree and to CI.
local t = require("harness")
local util = require("luamake.util")
local love = require("luamake.love")
local Project = require("luamake.project")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/love/run-" .. RUN_ID, name)
end

t.describe("love native contract", function()
  local function project_dir(name, files)
    local dir = fixture(name)
    util.remove_all(dir, ROOT)
    for rel, content in pairs(files) do
      util.write_file(util.join(dir, rel), content)
    end
    return dir
  end

  local function engine(dir)
    util.write_file(util.join(dir, "deps/love/src/love.cpp"), "-- engine\n")
    return util.join(dir, "deps/love")
  end

  local function sdk(dir)
    util.mkdir_p(util.join(dir, "sdk/tools"))
    util.write_file(util.join(dir, "sdk/tools/love_aot.lua"), "-- aot tool\n")
    return util.join(dir, "sdk")
  end

  t.it("requires main.lua", function()
    local dir = project_dir("not-a-game", { ["readme.txt"] = "x\n" })
    t.error_matches(function() love.discover(dir) end,
      "is not a LÖVE project %(main%.lua not found%)")
  end)

  t.it("validates the manifest format and version", function()
    local dir = project_dir("bad-manifest", {
      ["main.lua"] = "print(1)\n",
      ["love.project.lua"] = 'return { format = "nope", version = 1 }\n',
    })
    t.error_matches(function() love.load_manifest(dir) end, "expected format")
    util.write_file(util.join(dir, "love.project.lua"),
      'return { format = "luanc-love-project", version = 2 }\n')
    t.error_matches(function() love.load_manifest(dir) end, "unsupported manifest version")
  end)

  t.it("names a missing engine and a missing SDK", function()
    local dir = project_dir("missing-engine", { ["main.lua"] = "print(1)\n" })
    t.error_matches(function() love.engine_source(util.join(dir, "deps/love")) end,
      "engine source not found at")
    engine(dir)
    t.error_matches(function() love.sdk_root(util.join(dir, "sdk")) end,
      "LuaNC Native SDK not found at")
  end)

  t.it("checks a pinned engine commit in a git checkout", function()
    local dir = project_dir("engine-pin", { ["main.lua"] = "print(1)\n" })
    local src = engine(dir)
    t.ok(util.exec("git init -q " .. util.shell_quote(src)), "engine repo")
    util.exec("git -C " .. util.shell_quote(src) .. " add -A")
    util.exec("git -C " .. util.shell_quote(src)
      .. " -c user.email=t@t -c user.name=t commit -q -m engine")
    local head = util.trim(util.exec_capture("git -C " .. util.shell_quote(src) .. " rev-parse HEAD"))
    t.ok(love.engine_source(src, { engine = { love_commit = head:sub(1, 8) } }), "matching pin")
    t.error_matches(function()
      love.engine_source(src, { engine = { love_commit = "0000000000000000000000000000000000000000" } })
    end, "the manifest pins")
  end)

  t.it("builds the module graph and accepts engine modules", function()
    local dir = project_dir("graph", {
      ["main.lua"] = 'local f = require("lib.foo")\nrequire("love.graphics")\nrequire("table")\n',
      ["lib/foo.lua"] = "return 1\n",
    })
    local graph = love.module_graph(dir, { modules = { "main.lua", "lib/foo.lua" } })
    t.eq(#graph.modules, 2)
    t.eq(#graph.edges, 1)
    t.eq(graph.edges[1].from, "main.lua")
    t.eq(graph.edges[1].to, "lib/foo.lua")
  end)

  t.it("rejects an uncompiled require and a missing require", function()
    local dir = project_dir("graph-errors", {
      ["main.lua"] = 'require("lib.bar")\nrequire("nope")\n',
      ["lib/bar.lua"] = "return 1\n",
    })
    t.error_matches(function()
      love.module_graph(dir, { modules = { "main.lua" } })
    end, "lib/bar%.lua is not compiled")
    t.error_matches(function()
      love.module_graph(dir, { modules = { "main.lua", "lib/bar.lua" } })
    end, "require%(\"nope\"%): not found")
  end)

  t.it("rejects a manifest module that does not exist", function()
    local dir = project_dir("manifest-module", { ["main.lua"] = "print(1)\n" })
    t.error_matches(function()
      love.module_graph(dir, { modules = { "gone.lua" } })
    end, "manifest module gone%.lua not found")
  end)

  t.it("follows love.filesystem.load of a file and rejects a missing one", function()
    local dir = project_dir("load-edge", {
      ["main.lua"] = 'love.filesystem.load("data/mod.lua")\n',
      ["data/mod.lua"] = "return 1\n",
    })
    local graph = love.module_graph(dir, { modules = { "main.lua" } })
    t.eq(#graph.edges, 1)
    t.eq(graph.edges[1].to, "data/mod.lua")
    util.remove_all(util.join(dir, "data"), dir)
    t.error_matches(function()
      love.module_graph(dir, { modules = { "main.lua" } })
    end, "love%.filesystem%.load%(\"data/mod%.lua\"%): not found")
  end)

  t.it("plans the contract targets", function()
    local dir = project_dir("plan", {
      ["game/main.lua"] = "print(1)\n",
      ["game/love.project.lua"] = table.concat({
        'return { format = "luanc-love-project", version = 1, name = "g",',
        '  entry = "main.lua", modules = { "main.lua" }, assets = {},',
        '  engine = { love = "11.5", snippets = "auto" },',
        '  runtime = { mode = "strict" }, target = { os = "linux", arch = "x86_64" },',
        '  optimize = 1 }',
      }, "\n") .. "\n",
    })
    local engine_dir = engine(dir)
    local sdk_dir = sdk(dir)
    local plan = love.plan({ game = util.join(dir, "game"), engine = engine_dir, sdk = sdk_dir })
    t.eq(plan.framework, "love")
    t.eq(plan.experimental, true)
    t.eq(#plan.modules, 1)
    t.eq(#plan.targets, 5)
    t.eq(plan.targets[1], "love_engine")
    t.eq(plan.targets[5], "love_package")
    t.eq(plan.aot, util.join(sdk_dir, "tools/love_aot.lua"))
    t.eq(plan.manifest.name, "g")
    -- The Interop toolchain is reported, never reimplemented: the fixture
    -- SDK has only the AOT tool.
    t.eq(#plan.tools, #love.TOOLS)
    local by_name = {}
    for _, tool in ipairs(plan.tools) do by_name[tool.name] = tool end
    t.ok(by_name.aot.found)
    t.not_ok(by_name.build.found)
    t.not_ok(by_name.package.found)
  end)

  t.it("set_framework accepts love only", function()
    local dir = project_dir("framework", {
      ["xmake.lua"] = 'set_framework("love")\nlove_project { game = ".", engine = "deps/love" }\n',
    })
    local project = Project.new(dir, "xmake.lua"):load()
    t.eq(project.framework, "love")
    t.eq(project.love.game, ".")
    t.eq(project.love.engine, "deps/love")
    util.write_file(util.join(dir, "xmake.lua"), 'set_framework("other")\n')
    t.error_matches(function() Project.new(dir, "xmake.lua"):load() end, "unknown framework: other")
  end)

  t.it("check validates and build/package refuse without the Interop tree", function()
    local dir = project_dir("task", {
      ["xmake.lua"] = table.concat({
        'set_framework("love")',
        'love_project { game = "game", engine = "deps/love", sdk = "sdk" }',
      }, "\n") .. "\n",
      ["game/main.lua"] = "print(1)\n",
    })
    util.write_file(util.join(dir, "deps/love/src/love.cpp"), "-- engine\n")
    util.write_file(util.join(dir, "sdk/tools/love_aot.lua"), "-- aot\n")
    local project = Project.new(dir, "xmake.lua"):load()
    local task = require("luamake.love_task")
    task(project, { "check" })
    t.error_matches(function() task(project, { "build" }) end,
      "only 'check' runs on this branch")
    t.error_matches(function() task(project, { "package" }) end,
      "only 'check' runs on this branch")
    t.error_matches(function() task(project, { "nonsense" }) end,
      "unknown love subcommand")
  end)
end)
