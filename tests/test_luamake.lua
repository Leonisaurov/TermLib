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

  t.it("tells files, directories, symlinks and missing paths apart", function()
    local root = fixture_dir("dirprobe")
    util.remove_all(root, ROOT)
    util.mkdir_p(util.join(root, "sub"))
    util.write_file(util.join(root, "file.txt"), "x")
    util.exec("ln -s sub " .. util.shell_quote(util.join(root, "link")))
    util.exec("ln -s nowhere " .. util.shell_quote(util.join(root, "broken")))
    t.ok(util.is_dir(util.join(root, "sub")), "directory")
    t.not_ok(util.is_dir(util.join(root, "file.txt")), "regular file")
    t.ok(util.is_dir(util.join(root, "link")), "symlink to a directory")
    t.not_ok(util.is_dir(util.join(root, "broken")), "broken symlink")
    t.not_ok(util.is_dir(util.join(root, "missing")), "missing path")
    t.not_ok(util.is_dir(""), "empty path")
    t.ok(util.exists(util.join(root, "sub")), "exists: directory")
    t.ok(util.exists(util.join(root, "file.txt")), "exists: file")
    t.not_ok(util.exists(util.join(root, "missing")), "exists: missing")
  end)

  t.it("still sees a directory it cannot read", function()
    local dir = fixture_dir("dirprobe/locked")
    util.mkdir_p(dir)
    t.ok(util.exec("chmod 000 " .. util.shell_quote(dir)), "chmod")
    local seen = util.is_dir(dir)
    util.exec("chmod 755 " .. util.shell_quote(dir))
    t.ok(seen, "an unreadable directory still exists")
  end)

  t.it("captures command output when io.popen is unavailable", function()
    local saved = io.popen
    io.popen = function() error("'popen' not supported") end
    local ok, out = pcall(util.exec_capture, "printf luamake-popen-fallback")
    io.popen = saved
    t.ok(ok, tostring(out))
    t.eq(out, "luamake-popen-fallback")
  end)

  t.it("resolves an interpreter even without argv[-1]", function()
    -- `lua -e` (and embedded Lua) has no interpreter in argv; the result
    -- must still be an executable command (Termux has no "lua" alias).
    local repo = util.absolute(ROOT)
    local out = util.exec_capture(util.shell_quote(util.interpreter()) .. " -e "
      .. util.shell_quote(string.format(
        "package.path = %q .. ';' .. package.path; print(require('luamake.util').interpreter())",
        repo .. "/?.lua;" .. repo .. "/?/init.lua")))
    local resolved = util.trim(out or "")
    t.ok(resolved ~= "", "an interpreter name is returned")
    t.ok(util.exec("command -v " .. util.shell_quote(resolved) .. " >/dev/null 2>&1"),
      "the returned interpreter exists: " .. resolved)
  end)

  t.it("resolves relative paths against the process directory", function()
    local root = fixture_dir("cwd")
    util.mkdir_p(root)
    local repo = util.absolute(ROOT)
    local script = util.join(root, "abs.lua")
    util.write_file(script, string.format(
      "package.path = %q .. ';' .. package.path\n"
        .. "local u = require('luamake.util')\nprint(u.absolute('a/b'))\n",
      repo .. "/?.lua;" .. repo .. "/?/init.lua"))
    local out = util.exec_capture("cd " .. util.shell_quote(root) .. " && "
      .. util.shell_quote(util.interpreter()) .. " " .. util.shell_quote(util.absolute(script)))
    t.eq(util.trim(out or ""), util.absolute(root) .. "/a/b")
  end)
end)

t.describe("luamake cache hash", function()
  local cache = require("luamake.cache")

  -- The original algorithm, kept here as the reference: the optimized
  -- implementation must agree with it on every interpreter.
  local function mul32(a, b)
    local a_hi = math.floor(a / 65536)
    local a_lo = a % 65536
    return (a_hi * b % 65536 * 65536 + a_lo * b) % 4294967296
  end
  local function reference(s)
    local h = 2166136261
    for i = 1, #s do
      h = (mul32(h, 16777619) + s:byte(i)) % 4294967296
    end
    return string.format("%08x", h)
  end

  local binary = {}
  for i = 0, 255 do binary[#binary + 1] = string.char(i) end
  binary = table.concat(binary)
  local samples = {
    "", "a", "abc", string.rep("x", 1000), binary, string.rep(binary, 40),
    string.rep("\0", 513), "utf8 bytes: " .. string.char(0xc3, 0xa1, 0xe4, 0xbd, 0xa0),
  }

  t.it("matches the reference algorithm on text, binary and empty input", function()
    for _, sample in ipairs(samples) do
      t.eq(cache.hash(sample), reference(sample), "length " .. #sample)
    end
  end)

  t.it("has stable values across interpreters", function()
    -- Pinned from the reference algorithm; a per-interpreter difference
    -- (float vs integer arithmetic, sign, serialization) fails here.
    t.eq(cache.hash(""), "811c9dc5")
    t.eq(cache.hash("abc"), "13a1f429")
    t.eq(cache.hash(binary), "7d39ae45")
    t.eq(cache.hash(string.rep("\0", 513)), "b75e151f")
    t.eq(cache.hash(string.rep("x", 1000)), "f1a3bc65")
  end)

  t.it("is always eight lowercase hex digits", function()
    for _, sample in ipairs(samples) do
      t.ok(cache.hash(sample):match("^%x%x%x%x%x%x%x%x$"), "length " .. #sample)
    end
  end)

  local lanes = {
    { prime = 16777619, offset = 2166136261 },
    { prime = 2246822519, offset = 3735928559 },
    { prime = 3266489917, offset = 305419896 },
    { prime = 668265263, offset = 2712847316 },
  }
  local function reference_digest(s)
    local out = {}
    for index, lane in ipairs(lanes) do
      local h = lane.offset
      for i = 1, #s do
        h = (mul32(h, lane.prime) + s:byte(i)) % 4294967296
      end
      out[index] = string.format("%08x", h)
    end
    return table.concat(out)
  end

  t.it("computes the 128-bit digest and combined hashes identically", function()
    for _, sample in ipairs(samples) do
      local h, d = cache.hashes(sample)
      t.eq(h, cache.hash(sample), "hash length " .. #sample)
      t.eq(d, reference_digest(sample), "digest length " .. #sample)
      t.eq(cache.digest128(sample), reference_digest(sample), "single digest length " .. #sample)
    end
    t.eq(cache.digest128("abc"), "13a1f4292cea9d8bfdacdcfe18d572ce")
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

  t.it("limits the walk to the pattern's literal prefix without changing results", function()
    local root = fixture_dir("glob-prefix")
    util.remove_all(root, ROOT)
    util.mkdir_p(util.join(root, "src/deep"))
    util.mkdir_p(util.join(root, "other/src"))
    util.write_file(util.join(root, "src/a.c"), "")
    util.write_file(util.join(root, "src/deep/b.c"), "")
    util.write_file(util.join(root, "other/src/c.c"), "")
    glob.invalidate()
    t.eq(table.concat(glob.expand(root, "src/**.c"), ","), "src/a.c,src/deep/b.c")
    t.eq(table.concat(glob.expand(root, "src/*.c"), ","), "src/a.c")
    -- A pattern with no literal directory still scans everything.
    t.eq(table.concat(glob.expand(root, "**.c"), ","), "other/src/c.c,src/a.c,src/deep/b.c")
    t.eq(#glob.expand(root, "nothing/**/*.c"), 0)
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

t.describe("luamake inspect", function()
  t.it("summarizes projects, targets, edges and the dependency tree", function()
    local root = fixture_dir("inspect")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("core")
    set_kind("static")
    add_files("core.c")
target("lib")
    set_kind("static")
    add_files("lib.c")
    add_deps("core")
target("app")
    set_kind("binary")
    add_files("app.c")
    add_deps("lib")
]])
    write(root, "core.c", "int core(void) { return 0; }\n")
    write(root, "lib.c", "int lib(void) { return 0; }\n")
    write(root, "app.c", "int main(void) { return 0; }\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    local inspect = require("luamake.inspect")
    local names = inspect.target_names(project)
    t.eq(#names, 3)
    local summary = inspect.project(project)
    t.eq(#summary.targets, 3)
    local app = inspect.target(project, "app")
    t.eq(app.kind, "binary")
    t.eq(#app.deps, 1)
    t.eq(#inspect.edges(project), 2)
    local tree = inspect.tree(project)
    t.contains(tree, "app")
    t.contains(tree, "└─ lib")
    t.contains(tree, "└─ core")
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

  t.it("resolves remove_files relative to the including script", function()
    local root = fixture_dir("remove-files")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
includes("lib")
target("app")
    set_kind("binary")
    add_deps("lib")
    add_files("app.c")
]])
    write(root, "lib/xmake.lua", [[
target("lib")
    set_kind("static")
    add_files("*.c")
    remove_files("skip.c")
]])
    write(root, "lib/keep.c", "int keep(void) { return 1; }\n")
    write(root, "lib/skip.c", "int skip(void) { return 2; }\n")
    write(root, "app.c", "int main(void) { return 0; }\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    local files = project.target_map.lib.files
    t.eq(#files, 1)
    t.contains(files[1], "keep.c")
  end)

  t.it("expands add_files patterns with | exclusions", function()
    local root = fixture_dir("file-exclusions")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("app")
    set_kind("static")
    add_files("src/**.c|skip.c|impl/**.c")
]])
    write(root, "src/keep.c", "int keep(void) { return 1; }\n")
    write(root, "src/skip.c", "int skip(void) { return 2; }\n")
    write(root, "src/other.c", "int other(void) { return 3; }\n")
    write(root, "src/impl/deep.c", "int deep(void) { return 4; }\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    local files = project.target_map.app.files
    t.eq(#files, 2)
    for _, file in ipairs(files) do
      t.not_ok(file:find("skip.c", 1, true), "excluded file is not added")
    end
  end)

  t.it("maps vector extensions to compiler flags", function()
    local arch = require("luamake.toolchain").arch()
    if arch ~= "x86_64" and arch ~= "i386" then t.skip("x86 mapping only on this host") end
    util.remove_all(root, ROOT)
    write(root, "xmake.lua",
      'add_vectorexts("sse2")\ntarget("a")\n set_kind("phony")\n add_vectorexts("avx")\ntarget_end()\ntarget("b")\n set_kind("phony")\n')
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(table.concat(project:get("a").cflags, " "), "-msse2 -mavx")
    t.eq(table.concat(project:get("b").cflags, " "), "-msse2")
    t.error_matches(function() project:get("a"):add_vectorexts("nonsense") end, "unsupported vector extension")
  end)

  t.it("accepts Xmake's scoped target_end", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua",
      'target("a")\n set_kind("phony")\ntarget_end()\ntarget("b")\n set_kind("phony")\n')
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(#project.targets, 2)
  end)

  t.it("treats a project with no targets as a no-op like Xmake", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", 'set_project("empty")\n')
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(#project.targets, 0)
  end)

  t.it("expands $(projectdir) in compiler flags", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("a")
    set_kind("phony")
    add_cxxflags("-include $(projectdir)/inc.h")
    add_ldflags("$(projectdir)/build/lib")
]])
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    local dir = util.absolute(root)
    t.eq(project:get("a").cxxflags[1], "-include " .. dir .. "/inc.h")
    t.eq(project:get("a").ldflags[1], dir .. "/build/lib")
  end)

  t.it("exposes both os.is_file spellings and is_host", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
if os.is_file("xmake.lua") and os.isfile("xmake.lua") then add_defines("SAW_FILE") end
if os.is_dir(".") and os.isdir(".") then add_defines("SAW_DIR") end
if is_host(os.host()) then add_defines("HOST_SELF") end
if is_host() then add_defines("HOST_DEFAULT") end
if is_cross() then add_defines("CROSS") end
target("a")
    set_kind("phony")
]])
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    local joined = table.concat(project.defines, " ")
    t.contains(joined, "SAW_FILE")
    t.contains(joined, "SAW_DIR")
    t.contains(joined, "HOST_SELF")
    t.contains(joined, "HOST_DEFAULT")
    t.not_ok(joined:find("CROSS", 1, true), "host builds are not cross builds")
  end)

  t.it("expands wildcards in os.cp like Xmake", function()
    local cp_root = fixture_dir("os-cp")
    util.remove_all(cp_root, ROOT)
    util.mkdir_p(cp_root)
    write(cp_root, "a.h", "a")
    write(cp_root, "b.h", "b")
    write(cp_root, "xmake.lua", "")
    local repo = util.absolute(ROOT)
    write(cp_root, "cp.lua", string.format([[
package.path = %q .. "/?.lua;" .. package.path
local Project = require("luamake.project")
local env = Project.new(".", "xmake.lua"):load_file("xmake.lua")
env.os.cp("*.h", "include/pkg")
]], repo))
    local ok = util.exec("cd " .. util.shell_quote(cp_root) .. " && "
      .. util.shell_quote(util.interpreter()) .. " cp.lua")
    t.ok(ok, "os.cp glob failed")
    t.ok(util.exists(util.join(cp_root, "include/pkg/a.h")), "a.h copied")
    t.ok(util.exists(util.join(cp_root, "include/pkg/b.h")), "b.h copied")
  end)

  t.it("runs rule and target on_load hooks before on_config", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
rule("probe")
    on_load(function (target)
        target:add("defines", "FROM_RULE")
    end)
rule_end()

target("a")
    set_kind("phony")
    add_rules("probe")
    on_load(function (target)
        target:add("defines", "FROM_TARGET")
    end)
    on_config(function (target)
        for _, define in ipairs(target.defines) do
            if define == "FROM_RULE" then target:add("defines", "SEEN_BY_CONFIG") end
        end
    end)
]])
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    project:run_config_hooks()
    local target = project:get("a")
    local joined = table.concat(target.defines, " ")
    t.contains(joined, "FROM_RULE")
    t.contains(joined, "FROM_TARGET")
    t.contains(joined, "SEEN_BY_CONFIG")
  end)

  t.it("records set_installdir for install", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("a")
    set_kind("binary")
    add_files("a.lua")
    set_installdir(".")
]])
    write(root, "a.lua", "print('a')\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(project:get("a").installdir, ".")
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

  t.it("loads modules from an absolute directory outside the project", function()
    util.remove_all(root, ROOT)
    local ext = fixture_dir("project-ext")
    util.remove_all(ext, ROOT)
    util.mkdir_p(ext .. "/modules/acme")
    util.write_file(ext .. "/modules/acme/tools.lua",
      "local M = {}\nfunction M.configure(target) target:add('defines', 'EXT_OK=1') end\nreturn M\n")
    write(root, "xmake.lua", string.format([[
add_moduledirs(%q)
target("app")
    set_kind("phony")
    on_config("acme.tools.configure")
]], util.absolute(ext .. "/modules")))
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    project:run_config_hooks()
    local found = false
    for _, define in ipairs(project.target_map.app.defines) do
      if define == "EXT_OK=1" then found = true end
    end
    t.ok(found, "the external module did not configure the target")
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

    -- the bundle answers submodule requires after the entry module loads,
    -- like the source directory: require("mathx.double") must not fail
    local snippet = "package.path = " .. string.format("%q", util.join(root, "build/lib") .. "/?.lua")
      .. " .. ';' .. package.path; local m = require('mathx'); "
      .. "print(require('mathx.double')(21), m.double == require('mathx.double'))"
    local sub = util.exec_capture(util.shell_quote(util.interpreter()) .. " -e " .. util.shell_quote(snippet))
    t.eq(util.trim(sub or ""), "42\ttrue")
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

  t.it("runs before_clean and after_clean hooks", function()
    local root = fixture_dir("clean-hooks")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("a")
    set_kind("phony")
    before_clean(function (target)
        os.mkdir(target.project.rootdir .. "/before-marker")
    end)
    after_clean(function (target)
        io.writefile(target.project.rootdir .. "/after-marker", target.kind)
    end)
]])
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    require("luamake.tasks").clean(project, {}, {})
    t.ok(util.exists(util.join(root, "before-marker")), "before_clean ran")
    t.eq(read(root, "after-marker"), "phony")
  end)

  t.it("records set_group and resolves os.scriptdir per script", function()
    local root = fixture_dir("group-scriptdir")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
includes("lib")
target("a")
    set_kind("phony")
    set_group("tools")
]])
    write(root, "lib/xmake.lua", [[
target("b")
    set_kind("phony")
    add_defines("LIBDIR=" .. os.scriptdir())
]])
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(project:get("a").group, "tools")
    t.eq(project:get("b").defines[1], "LIBDIR=" .. util.join(root, "lib"))
  end)

  t.it("records package patches with version and checksum", function()
    local root = fixture_dir("pkg-patches")
    util.remove_all(root, ROOT)
    local hash = string.rep("ab", 32)
    write(root, "repo/packages/p/xmake.lua", string.format([[
package("p")
    add_urls("https://example.invalid/p-$(version).tar.gz")
    add_versions("1.0.0", "%s")
    add_patches("1.0.0", "patches/fix.patch", "%s")
    add_patches("patches/always.patch", "%s")
    on_install(function (package) end)
package_end()
]], hash, hash, hash))
    local def = require("luamake.pkgdef").load(util.join(root, "repo/packages/p/xmake.lua"))
    t.eq(#def.patches, 2)
    t.eq(def.patches[1].version, "1.0.0")
    t.eq(def.patches[1].file, "patches/fix.patch")
    t.eq(def.patches[1].sha256, hash)
    t.eq(def.patches[2].version, nil, "no version means every version")
    t.eq(def.patches[2].file, "patches/always.patch")
  end)

  t.it("installs only the requested, installable targets", function()
    local root = fixture_dir("install")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("lib")
    set_kind("bundle")
    set_basedir("src")
    set_entrymodule("mylib")
    add_files("src/mylib/**.lua")
    set_outputdir("build/lib")
target("checks")
    set_kind("test")
    add_files("tests/run.lua")
    set_outputdir("build/tests")
target("tool")
    set_kind("binary")
    add_files("app/main.lua")
    set_outputdir("build/bin")
]])
    write(root, "src/mylib/init.lua", "return { ok = true }\n")
    write(root, "tests/run.lua", "print('tests')\n")
    write(root, "app/main.lua", "print('tool')\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    local tasks = require("luamake.tasks")
    local prefix = util.join(root, "prefix")
    tasks.install(project, { prefix, "lib" }, {})
    -- the bundle artifact is named after the target ("lib"), not the entry
    t.ok(util.exists(util.join(prefix, "lib/lib.lua")), "requested bundle installed")
    t.not_ok(util.exists(util.join(prefix, "bin/tool")), "unrequested target installed")
    t.not_ok(util.exists(util.join(prefix, "tests")), "test target installed")
    -- the default set still never installs a test target's working directory
    tasks.install(project, { prefix }, {})
    t.ok(util.exists(util.join(prefix, "bin/tool")), "default binary installed")
    t.not_ok(util.exists(util.join(prefix, "tests")), "test target never installed")
    tasks.uninstall(project, { prefix }, {})
    t.not_ok(util.exists(util.join(prefix, "lib/lib.lua")), "bundle removed")
    t.not_ok(util.exists(util.join(prefix, "bin/tool")), "binary removed")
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

    -- --force is honored: a no-op build is silent, a forced one rebuilds
    local log_path = util.join(root, "build.log")
    local function capture_build(opts)
      local file = assert(io.open(log_path, "w"))
      local saved_print = print
      print = function(...)
        local parts = {}
        for index = 1, select("#", ...) do parts[index] = tostring(select(index, ...)) end
        file:write(table.concat(parts, "\t"), "\n")
      end
      local ok, err = pcall(require("luamake.build").build, project, { project:get("lib") }, opts)
      print = saved_print
      file:close()
      if not ok then error(err, 0) end
      return util.read_file(log_path) or ""
    end
    t.not_contains(capture_build({}), "built lib (bundle)")
    t.contains(capture_build({ force = true }), "built lib (bundle)")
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
    set_pcheader("stdafx.h")
]])
    t.error_matches(function() Project.new(root, "xmake.lua"):load() end, "not supported")
  end)

  t.it("expands config variables and project-scope target defaults", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
option("kind", {default = "static"})
set_kind("$(kind)")
add_includedirs("inc")
target("a")
    add_files("a.c")
]])
    write(root, "a.c", "int a(void) { return 0; }\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(project.target_map.a.kind, "static")
    t.eq(project.includedirs[1], "inc")
  end)

  t.it("applies option flags through add_options", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
option("pic")
    add_cxflags("-fPIC")
option_end()
target("a")
    set_kind("static")
    add_files("a.c")
    add_options("pic")
]])
    write(root, "a.c", "int a(void) { return 0; }\n")
    glob.invalidate()
    local project = Project.new(root, "xmake.lua", { pic = true }):load()
    t.eq(project.target_map.a.option_names[1], "pic")
    t.eq(project.option_map.pic.flags.cflags[1], "-fPIC")
  end)

  t.it("includes directories and globs relative to the script", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", 'includes("sub", "mods/*.lua")\ntarget("top")\n set_kind("phony")\n')
    write(root, "sub/xmake.lua", 'target("sub")\n set_kind("phony")\n')
    write(root, "mods/one.lua", 'target("one")\n set_kind("phony")\n')
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.ok(project.target_map.sub)
    t.ok(project.target_map.one)
  end)

  t.it("registers custom tasks", function()
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("a")
    set_kind("phony")
task("hello")
    on_run(function() return 1 end)
    set_menu {usage = "luamake hello"}
]])
    glob.invalidate()
    local project = Project.new(root, "xmake.lua"):load()
    t.ok(project.task_map.hello)
    t.eq(type(project.task_map.hello.on_run), "function")
    t.eq(project.task_map.hello.menu.usage, "luamake hello")
  end)

  util.remove_all(FIXTURES, ROOT)
end)

t.describe("luamake extension manifests", function()
  local function project_with(name, files)
    local root = fixture_dir("ext-" .. name)
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", 'includes("ext")\ntarget("app")\n set_kind("phony")\n')
    for rel, content in pairs(files or {}) do write(root, rel, content) end
    glob.invalidate()
    return Project.new(root, "xmake.lua")
  end

  t.it("collects declarations from included extensions", function()
    local project = project_with("ok", {
      ["ext/xmake.lua"] = [[
local ext = require("luamake.extension")
ext.declare{ name = "acme.core", version = "1.2.0",
  provides = { modules = { "acme.tools" } } }
]],
    }):load()
    t.ok(project.extensions, "a registry is attached")
    t.eq(#project.extensions:list(), 1)
    local entry = project.extensions:get("acme.core")
    t.eq(entry.version, "1.2.0")
    t.eq(entry.provides.modules[1], "acme.tools")
  end)

  t.it("checks requirements against declared extensions and luamake", function()
    local project = project_with("requires", {
      ["ext/xmake.lua"] = [[
local ext = require("luamake.extension")
ext.declare{ name = "acme.base", version = "1.0.0" }
ext.declare{ name = "acme.extra", version = "1.0.0",
  requires = { "acme.base>=1.0", "luamake>=0.1" } }
]],
    }):load()
    t.eq(#project.extensions:list(), 2)
  end)

  t.it("reports a missing requirement", function()
    local project = project_with("missing", {
      ["ext/xmake.lua"] = [[
require("luamake.extension").declare{ name = "acme.extra", version = "1.0.0",
  requires = { "acme.ghost" } }
]],
    })
    t.error_matches(function() project:load() end, "requires missing extension 'acme.ghost'")
  end)

  t.it("reports an incompatible luamake version", function()
    local project = project_with("version", {
      ["ext/xmake.lua"] = [[
require("luamake.extension").declare{ name = "acme.future", version = "1.0.0",
  requires = { "luamake>=99.0" } }
]],
    })
    t.error_matches(function() project:load() end, "is not satisfied by luamake")
  end)

  t.it("reports duplicate extension names and providers", function()
    local dup = project_with("dup", {
      ["ext/xmake.lua"] = [[
local ext = require("luamake.extension")
ext.declare{ name = "acme.same", version = "1.0.0" }
ext.declare{ name = "acme.same", version = "2.0.0" }
]],
    })
    t.error_matches(function() dup:load() end, "duplicate extension 'acme.same'")
    local provider = project_with("provider", {
      ["ext/xmake.lua"] = [[
local ext = require("luamake.extension")
ext.declare{ name = "acme.one", version = "1.0.0", provides = { rules = { "rust.lib" } } }
ext.declare{ name = "acme.two", version = "1.0.0", provides = { rules = { "rust.lib" } } }
]],
    })
    t.error_matches(function() provider:load() end, "provided by both")
  end)

  t.it("detects dependency cycles", function()
    local project = project_with("cycle", {
      ["ext/xmake.lua"] = [[
local ext = require("luamake.extension")
ext.declare{ name = "acme.a", version = "1.0.0", requires = { "acme.b" } }
ext.declare{ name = "acme.b", version = "1.0.0", requires = { "acme.a" } }
]],
    })
    t.error_matches(function() project:load() end, "extension dependency cycle")
  end)
end)

t.describe("luamake lock", function()
  local lock = require("luamake.lock")

  t.it("is exclusive within a process and released", function()
    local path = fixture_dir("lock/basic") .. ".lock"
    util.remove_all(path, ROOT)
    local release = lock.acquire_path(path)
    t.ok(util.is_dir(path), "the lock directory exists while held")
    t.error_matches(function() lock.acquire_path(path) end, "held by another")
    release()
    t.not_ok(util.exists(path), "released")
    release() -- idempotent
  end)

  t.it("reclaims a stale lock", function()
    local path = fixture_dir("lock/stale") .. ".lock"
    util.remove_all(path, ROOT)
    util.mkdir_p(path)
    util.write_file(util.join(path, "pid"), "999999\n") -- no such process
    local release = lock.acquire_path(path)
    t.ok(util.is_dir(path))
    release()
    t.not_ok(util.exists(path))
  end)

  t.it("treats another user's live process as a holder", function()
    local path = fixture_dir("lock/otheruser") .. ".lock"
    util.remove_all(path, ROOT)
    util.mkdir_p(path)
    util.write_file(util.join(path, "pid"), "1\n") -- init, alive, another user
    t.error_matches(function() lock.acquire_path(path) end, "held by another")
    t.eq((util.read_file(util.join(path, "pid")) or ""):gsub("%s", ""), "1",
      "the live lock was modified")
    util.remove_all(path, ROOT)
  end)

  t.it("gives up at the deadline when the lock cannot be reclaimed", function()
    if util.trim(util.exec_capture("id -u") or "") == "0" then
      -- root ignores directory permissions, so the reclaim cannot be blocked
      t.skip("running as root: permissions cannot make the lock unreclaimable")
    end
    local dir = fixture_dir("lock/readonly")
    util.remove_all(dir, ROOT)
    util.mkdir_p(dir .. "/held.lock")
    util.write_file(dir .. "/held.lock/pid", "999999\n") -- a dead owner
    util.exec("chmod 555 " .. util.shell_quote(dir))      -- reclaim cannot mkdir
    local ok, err = pcall(lock.acquire_path, dir .. "/held.lock", { timeout = 1 })
    util.exec("chmod 755 " .. util.shell_quote(dir))
    t.not_ok(ok, "acquired a lock it could not reclaim")
    t.contains(tostring(err), "held by another")
    util.remove_all(dir, ROOT)
  end)

  t.it("gives up at the deadline when a live holder does not exit", function()
    local path = fixture_dir("lock/deadline") .. ".lock"
    util.remove_all(path, ROOT)
    util.mkdir_p(path)
    local pidfile = fixture_dir("lock/deadline.pid")
    os.remove(pidfile)
    os.execute("sh -c 'sleep 5 & echo $! > " .. util.shell_quote(pidfile) .. "'")
    local pid
    for _ = 1, 100 do
      pid = (util.read_file(pidfile) or ""):gsub("%s", "")
      if pid ~= "" then break end
      os.execute("sleep 0.01")
    end
    t.ok(pid ~= "", "the holder process did not start")
    util.write_file(util.join(path, "pid"), pid .. "\n")
    t.error_matches(function() lock.acquire_path(path, { timeout = 1 }) end,
      "held by another")
    util.exec("kill " .. pid .. " 2>/dev/null")
    util.remove_all(path, ROOT)
  end)

  t.it("waits for a live holder that exits", function()
    local path = fixture_dir("lock/wait") .. ".lock"
    util.remove_all(path, ROOT)
    util.mkdir_p(path)
    local pidfile = fixture_dir("lock/wait.pid")
    os.remove(pidfile)
    -- a real process that stays alive ~0.8 s, without inheriting a pipe
    os.execute("sh -c 'sleep 0.8 & echo $! > " .. util.shell_quote(pidfile) .. "'")
    local pid
    for _ = 1, 100 do
      pid = (util.read_file(pidfile) or ""):gsub("%s", "")
      if pid ~= "" then break end
      os.execute("sleep 0.01")
    end
    t.ok(pid ~= "", "the helper process did not start")
    util.write_file(util.join(path, "pid"), pid .. "\n")
    local function clock_ns()
      return tonumber(util.trim(util.exec_capture("date +%s%N") or "0")) or 0
    end
    local started = clock_ns()
    local release = lock.acquire_path(path, { timeout = 5 })
    local elapsed = (clock_ns() - started) / 1e9
    -- The acquisition waited for the holder instead of racing it. The
    -- elapsed time is asserted rather than the process: in containers the
    -- orphaned holder can stay a zombie, which process_alive treats as dead.
    t.ok(elapsed >= 0.3, "did not wait for the holder: " .. string.format("%.2f s", elapsed))
    release()
  end)
end)

t.describe("luamake product workflow", function()
  local tasks = require("luamake.tasks")
  local inspect = require("luamake.inspect")
  local json = require("luamake.json")

  t.it("writes useful bytes only when content changes", function()
    local root = fixture_dir("changed")
    util.remove_all(root, ROOT)
    local path = util.join(root, "out.txt")
    t.eq(util.write_file_if_changed(path, "one\n"), true)
    t.eq(util.write_file_if_changed(path, "one\n"), false)
    t.eq(util.write_file_atomic_if_changed(path, "two\n"), true)
    t.eq(util.read_file(path), "two\n")
    t.eq(util.write_file_atomic_if_changed(path, "two\n"), false)
  end)

  t.it("init creates a conventional Lua project with a test target", function()
    local root = fixture_dir("init-lua")
    util.remove_all(root, ROOT)
    tasks.init({ "init", root }, { name = "demo" })
    t.ok(util.exists(util.join(root, "xmake.lua")))
    t.ok(util.exists(util.join(root, "main.lua")))
    t.ok(util.exists(util.join(root, "src/demo.lua")))
    t.ok(util.exists(util.join(root, "tests/run.lua")))
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(project.name, "demo")
    t.eq(#project.targets, 2)
    t.eq(inspect.default_run(project), "demo")
    t.contains(util.read_file(util.join(root, "xmake.lua")), 'add_files("main.lua", "src/demo.lua")')
  end)

  t.it("init rejects a non-empty directory and invalid template", function()
    local root = fixture_dir("init-nonempty")
    util.remove_all(root, ROOT)
    util.write_file(util.join(root, "keep.txt"), "x")
    t.error_matches(function() tasks.init({ "init", root }, { name = "x" }) end, "not empty")
    t.error_matches(function()
      tasks.init({ "init", fixture_dir("init-bad") }, { template = "nope" })
    end, "unknown init template")
    t.eq(util.read_file(util.join(root, "keep.txt")), "x")
  end)

  t.it("default_run chooses a binary, not a library or test", function()
    local root = fixture_dir("run-target")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("lib")
  set_kind("bundle")
  set_basedir("src")
  set_entrymodule("lib")
  add_files("src/**.lua")
target("checks")
  set_kind("test")
  add_files("tests/run.lua")
target("tool")
  set_kind("binary")
  add_files("main.lua")
]])
    write(root, "src/lib.lua", "return 1\n")
    write(root, "tests/run.lua", "return true\n")
    write(root, "main.lua", "print('ok')\n")
    local project = Project.new(root, "xmake.lua"):load()
    t.eq(inspect.default_run(project), "tool")
  end)

  t.it("list/graph JSON is machine readable and deterministic", function()
    local root = fixture_dir("json")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
target("core")
  set_kind("static")
  add_files("core.c")
target("app")
  set_kind("binary")
  add_files("app.c")
  add_deps("core")
]])
    write(root, "core.c", "int c(void) { return 1; }\n")
    write(root, "app.c", "int c(void); int main(void) { return c(); }\n")
    local project = Project.new(root, "xmake.lua"):load()
    local captured = {}
    local old_print = print
    print = function(line) captured[#captured + 1] = line end
    local ok, err = pcall(function()
      tasks.inspect(project, {}, { json = true })
      tasks.list(project, {}, { json = true })
      tasks.graph(project, {}, { json = true })
    end)
    print = old_print
    t.ok(ok, tostring(err))
    local decoded = require("termlib.json")
    local summary = decoded.decode(captured[1])
    t.eq(summary.name, nil) -- set_project absent -> null/omitted
    t.eq(#summary.targets, 2)
    t.eq(summary.run_target, "app")
    local listing = decoded.decode(captured[2])
    t.eq(#listing.targets, 2)
    local graph = decoded.decode(captured[3])
    t.eq(#graph.nodes, 2)
    t.eq(graph.edges[1].from, "app")
    t.eq(graph.edges[1].to, "core")
  end)

  t.it("packages a generic project's own files reproducibly", function()
    local root = fixture_dir("package-generic")
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", [[
set_project("hello")
set_version("0.2.0")
target("hello")
  set_kind("binary")
  add_files("main.lua", "src/greet.lua")
]])
    write(root, "main.lua", "print(require('greet').hi)\n")
    write(root, "src/greet.lua", "return { hi = 'hi' }\n")
    write(root, "README.md", "# hello\n")
    write(root, "build/stale.txt", "do not ship\n")
    local project = Project.new(root, "xmake.lua"):load()
    local log = require("luamake.log")
    local old_step, old_ok, old_info = log.step, log.ok, log.info
    log.step, log.ok, log.info = function() end, function() end, function() end
    for _ = 1, 2 do tasks.package(project, {}, {}) end
    log.step, log.ok, log.info = old_step, old_ok, old_info
    local archive = util.join(root, "build/hello-0.2.0.tar.gz")
    t.ok(util.exists(archive), "archive exists")
    local listing = util.exec_capture("tar -tzf " .. util.shell_quote(archive) .. " | sort")
    t.contains(listing, "xmake.lua")
    t.contains(listing, "main.lua")
    t.contains(listing, "src/greet.lua")
    t.not_contains(listing, "tests/run.lua")
    t.not_contains(listing, "stale.txt")
    t.not_contains(listing, ".luamake")
    local digest = util.trim(util.exec_capture("sha256sum " .. util.shell_quote(archive) .. " | cut -d' ' -f1"))
    tasks.package(project, {}, {})
    local digest2 = util.trim(util.exec_capture("sha256sum " .. util.shell_quote(archive) .. " | cut -d' ' -f1"))
    t.eq(digest2, digest, "two packages of the same tree are byte-identical")
  end)

  t.it("exports inspect.project and json encoder", function()
    t.eq(json.encode({ a = 1, b = json.array({ "x", "y" }) }), '{"a":1,"b":["x","y"]}')
  end)
end)
