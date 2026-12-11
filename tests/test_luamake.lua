-- Tests for the pure-Lua build tool (luamake).
local t = require("harness")
local util = require("luamake.util")
local glob = require("luamake.glob")
local graph = require("luamake.graph")
local Project = require("luamake.project")

local ROOT = t.root or "."
-- Unique per process so parallel interpreter runs never share fixtures.
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
local FIXTURES = util.join(ROOT, "build/tests/fixtures", "run-" .. RUN_ID)

local function fixture_dir(name)
  return util.join(FIXTURES, name)
end

local function write(root, rel, content)
  util.write_file(util.join(root, rel), content)
end

local function read(root, rel)
  return util.read_file(util.join(root, rel))
end

t.describe("luamake util", function()
  t.it("normalizes and joins paths", function()
    t.eq(util.normalize("a/./b/../c"), "a/c")
    t.eq(util.normalize("./x"), "x")
    t.eq(util.join("a", "b", "c"), "a/b/c")
    t.eq(util.join("a", "../b"), "b")
  end)

  t.it("computes relative paths", function()
    t.eq(util.relative(".", "src/a.lua"), "src/a.lua")
    t.eq(util.relative("src", "src/termlib/init.lua"), "termlib/init.lua")
    t.eq(util.relative("src/termlib", "tests/a.lua"), "../../tests/a.lua")
    t.eq(util.relative("a/b", "a/b"), ".")
  end)

  t.it("splits dirname/basename/extension", function()
    t.eq(util.dirname("a/b/c.lua"), "a/b")
    t.eq(util.basename("a/b/c.lua"), "c.lua")
    t.eq(util.extension("a/b/c.lua"), "lua")
    t.eq(util.dirname("c.lua"), ".")
  end)
end)

t.describe("luamake glob", function()
  t.it("converts globs to patterns", function()
    t.ok(glob.match("*.lua", "a.lua"))
    t.not_ok(glob.match("*.lua", "a.txt"))
    t.ok(glob.match("src/**.lua", "src/a/b/c.lua"))
    t.not_ok(glob.match("src/*.lua", "src/a/b.lua"))
    t.ok(glob.match("src/?.lua", "src/a.lua"))
    t.not_ok(glob.match("src/?.lua", "src/ab.lua"))
  end)
end)

t.describe("luamake graph", function()
  t.it("orders dependencies first", function()
    local map = {
      app = { name = "app", deps = { "lib" } },
      lib = { name = "lib", deps = { "core" } },
      core = { name = "core", deps = {} },
    }
    local order = graph.sort({ map.app }, map)
    t.eq(order[1].name, "core")
    t.eq(order[2].name, "lib")
    t.eq(order[3].name, "app")
  end)

  t.it("detects dependency cycles", function()
    local map = {
      a = { name = "a", deps = { "b" } },
      b = { name = "b", deps = { "a" } },
    }
    t.error_matches(function() graph.sort({ map.a }, map) end, "dependency cycle")
  end)

  t.it("computes the dependency closure", function()
    local map = {
      app = { name = "app", deps = { "lib" } },
      lib = { name = "lib", deps = {} },
      other = { name = "other", deps = {} },
    }
    local closure = graph.closure({ map.app }, map)
    t.eq(#closure, 2)
    t.eq(closure[2].name, "app")
  end)
end)

t.describe("luamake project", function()
  local root = fixture_dir("project")

  local function make_project()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
set_project("fixture")
set_version("0.1.0")
add_includedirs("src")

target("mathx")
    set_kind("bundle")
    set_basedir("src")
    set_entrymodule("mathx")
    add_files("src/mathx/**.lua")
    set_outputdir("build/lib")

target("hello")
    set_kind("binary")
    add_files("app/main.lua")
    add_deps("mathx")
    set_outputdir("build/bin")

target("all")
    set_kind("phony")
    add_deps("hello")
    on_run(function()
        print("phony ran")
    end)
]])
    write(root, "src/mathx/init.lua", [[
local double = require("mathx.double")
return { double = double }
]])
    write(root, "src/mathx/double.lua", [[
return function(n) return n * 2 end
]])
    write(root, "app/main.lua", [[
local mathx = require("mathx")
print(mathx.double(21))
]])
    glob.invalidate()
    return Project.new(root, "xmake.lua"):load()
  end

  t.it("loads the xmake.lua DSL", function()
    local project = make_project()
    t.eq(project.name, "fixture")
    t.eq(project.version, "0.1.0")
    t.eq(#project.targets, 3)
    t.eq(project.target_map.mathx.kind, "bundle")
    t.eq(#project.target_map.mathx.files, 2)
    t.eq(project.includedirs[1], "src")
  end)

  t.it("rejects unknown dependency targets", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", 'target("a")\n set_kind("phony")\n add_deps("nope")\n')
    glob.invalidate()
    t.error_matches(function() Project.new(root, "xmake.lua"):load() end, "unknown target")
  end)

  t.it("rejects invalid kinds", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", 'target("a")\n set_kind("rocket")\n')
    t.error_matches(function() Project.new(root, "xmake.lua"):load() end, "invalid kind")
  end)

  t.it("builds, bundles, runs and rebuilds incrementally", function()
    local project = make_project()
    local build = require("luamake.build")
    build.build(project, { project.target_map.mathx, project.target_map.hello }, {})

    local launcher = util.join(root, "build/bin/hello")
    t.ok(util.exists(launcher), "launcher exists")
    local out = util.exec_capture(util.shell_quote(util.interpreter()) .. " " .. util.shell_quote(launcher))
    t.eq(util.trim(out or ""), "42")

    -- second build is a no-op: the cache signature stays the same
    local cache_lib = require("luamake.cache")
    local cache_file = util.join(root, ".luamake/cache.lua")
    local sig1 = cache_lib.new(cache_file):get("target:hello").sig
    build.build(project, { project.target_map.hello }, {})
    local sig2 = cache_lib.new(cache_file):get("target:hello").sig
    t.eq(sig1, sig2)

    -- touching the source changes the signature and the output
    write(root, "app/main.lua", [[
local mathx = require("mathx")
print(mathx.double(50))
]])
    glob.invalidate()
    project = Project.new(root, "xmake.lua"):load()
    build.build(project, { project.target_map.hello }, {})
    local sig3 = cache_lib.new(cache_file):get("target:hello").sig
    t.ok(sig3 ~= sig1, "signature changed after edit")
    out = util.exec_capture(util.shell_quote(util.interpreter()) .. " " .. util.shell_quote(launcher))
    t.eq(util.trim(out or ""), "100")
  end)

  t.it("runs phony target hooks", function()
    local project = make_project()
    local target = project.target_map.all
    local ran = false
    target.hooks.run = function() ran = true end
    local tasks = require("luamake.tasks")
    tasks.run(project, { "all" }, { force = true })
    t.ok(ran)
  end)

  t.it("cleans outputs", function()
    local project = make_project()
    require("luamake.build").build(project, { project.target_map.hello }, {})
    t.ok(util.exists(util.join(root, "build/bin")))
    require("luamake.tasks").clean(project, {}, {})
    t.not_ok(util.exists(util.join(root, "build/bin")), "bin removed")
    t.not_ok(util.exists(util.join(root, "build/lib")), "lib removed")
    t.not_ok(util.exists(util.join(root, ".luamake")), "cache removed")
  end)

  t.it("runs custom rules on Lua targets", function()
    local root = fixture_dir("rules")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
rule("mark")
    set_extensions(".lua")
    on_build_file(function(target, sourcefile)
        os.exec("echo " .. sourcefile .. " >> " .. target.project.rootdir .. "/rule.log")
    end)
rule_end()

target("lib")
    set_kind("bundle")
    set_basedir("src")
    set_entrymodule("m")
    add_files("src/**.lua")
    add_rules("mark")
    set_outputdir("build/lib")
]])
    write(root, "src/m.lua", "return 1\n")
    write(root, "src/other.lua", "return 2\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    require("luamake.build").build(project, { project:get("lib") }, {})
    local rule_log = util.read_file(util.join(root, "rule.log")) or ""
    t.contains(rule_log, "src/m.lua")
    t.contains(rule_log, "src/other.lua")
  end)

  t.it("evaluates options, modes and per-OS conditionals", function()
    local root = fixture_dir("options")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
option("mode")
    set_default("release")
option_end()

if is_mode("debug") then
    target("debug_target")
        set_kind("phony")
else
    target("release_target")
        set_kind("phony")
end
if is_os("linux") then
    target("linux_target")
        set_kind("phony")
end
]])
    local release = Project.new(root, "xmake.lua"):load()
    t.ok(release:get("release_target"))
    t.not_ok(release:get("debug_target"))
    t.ok(release:get("linux_target"))
    local debug = Project.new(root, "xmake.lua", { mode = "debug" }):load()
    t.ok(debug:get("debug_target"))
  end)

  t.it("reports unsupported xmake APIs with a clear diagnostic", function()
    local root = fixture_dir("unsupported")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("x")
    set_kind("phony")
    set_optimize("fastest")
]])
    t.error_matches(function() Project.new(root, "xmake.lua"):load() end, "not supported")
  end)

  util.remove_all(FIXTURES, ROOT)
end)
