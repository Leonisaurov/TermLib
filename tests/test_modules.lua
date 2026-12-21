-- Tests for the C++ modules backends with real compiles:
--   GCC   - implicit BMI cache through -fmodules-ts
--   Clang - explicit PCM per interface (--precompile), objects from the PCM
--           and the transitive -fmodule-file closure for importers
-- A backend that the installed compiler does not support is skipped, never
-- faked: the probe itself is a real compile.
local t = require("harness")
local util = require("luamake.util")
local Project = require("luamake.project")
local build = require("luamake.build")
local glob = require("luamake.glob")

local ROOT = t.root or "."
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/modules/run-" .. RUN_ID, name)
end

local function write(root, rel, content)
  util.write_file(util.join(root, rel), content)
end

local function make_project(root, script, files)
  util.remove_all(root, ROOT)
  write(root, "xmake.lua", script)
  for rel, content in pairs(files) do write(root, rel, content) end
  glob.invalidate()
  return Project.new(root, "xmake.lua"):load()
end

local function build_target(root, name, opts)
  local project = Project.new(root, "xmake.lua"):load()
  build.build(project, { project:get(name) }, opts or {})
  return project
end

local function run_bin(root, rel)
  return util.exec_capture("cd " .. util.shell_quote(root) .. " && ./"
    .. util.shell_quote(rel) .. " 2>&1")
end

-- Object content is deterministic: a rebuild can produce identical bytes, so
-- the file timestamp proves whether the task really ran.
local function object_stamp(project, target, source)
  local path = util.join(project.rootdir, project:get(target):objectfile(source))
  return util.trim(util.exec_capture("stat -c %y " .. util.shell_quote(path) .. " 2>/dev/null") or "")
end

local SCRIPT = [[
target("modapp")
    set_kind("binary")
    set_toolchains("%s")
    set_languages("c++20")
    add_files("src/*.cppm", "src/*.cpp")
]]

local MAIN = [[
import hello;
#include <cstdio>
int main() { std::printf("%d\n", greet()); return 0; }
]]

t.describe("C++ modules", function()
  t.it("GCC backend: build, incremental no-op and interface invalidation", function()
    if build.modules_probe("g++").backend ~= "gcc" then
      t.skip("g++ does not support -fmodules-ts")
    end
    local root = fixture("gcc")
    make_project(root, string.format(SCRIPT, "gcc"), {
      ["src/hello.cppm"] = "export module hello;\nexport int greet() { return 42; }\n",
      ["src/main.cpp"] = MAIN,
    })
    local project = build_target(root, "modapp")
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "42")

    local before = object_stamp(project, "modapp", "src/main.cpp")
    os.execute("sleep 0.02")
    build_target(root, "modapp")
    t.eq(object_stamp(project, "modapp", "src/main.cpp"), before, "no-op rebuilt the importer")

    write(root, "src/hello.cppm", "export module hello;\nexport int greet() { return 43; }\n")
    build_target(root, "modapp")
    t.ok(object_stamp(project, "modapp", "src/main.cpp") ~= before,
      "the importer was not invalidated by an interface change")
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "43")
  end)

  t.it("GCC backend: partitions, implementation units and transitives", function()
    if build.modules_probe("g++").backend ~= "gcc" then
      t.skip("g++ does not support -fmodules-ts")
    end
    local root = fixture("gcc-partitions")
    make_project(root, string.format(SCRIPT, "gcc"), {
      ["src/base.cppm"] = "export module base;\nexport int seven() { return 7; }\n",
      ["src/math-ops.cppm"] = "export module math:ops;\nimport base;\n"
        .. "export int add(int a, int b) { return a + b + seven() - 7; }\n",
      ["src/math.cppm"] = "export module math;\nexport import :ops;\nexport int twice(int x);\n",
      ["src/math.cpp"] = "module math;\nint twice(int x) { return add(x, x); }\n",
      ["src/main.cpp"] = "import math;\n#include <cstdio>\n"
        .. "int main() { std::printf(\"%d\\n\", twice(21)); return 0; }\n",
    })
    local project = Project.new(root, "xmake.lua"):load()
    build.build(project, { project:get("modapp") }, { jobs = 2 })
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "42")
  end)

  t.it("Clang backend: build, no-op and interface invalidation", function()
    if build.modules_probe("clang++").backend ~= "clang" then
      t.skip("clang++ does not support the PCM pipeline")
    end
    local root = fixture("clang")
    make_project(root, string.format(SCRIPT, "clang"), {
      ["src/hello.cppm"] = "export module hello;\nexport int greet() { return 42; }\n",
      ["src/main.cpp"] = MAIN,
    })
    local project = build_target(root, "modapp")
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "42")

    local before = object_stamp(project, "modapp", "src/main.cpp")
    os.execute("sleep 0.02")
    build_target(root, "modapp")
    t.eq(object_stamp(project, "modapp", "src/main.cpp"), before, "no-op rebuilt the importer")

    write(root, "src/hello.cppm", "export module hello;\nexport int greet() { return 44; }\n")
    build_target(root, "modapp")
    t.ok(object_stamp(project, "modapp", "src/main.cpp") ~= before,
      "the importer was not invalidated by an interface change")
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "44")
  end)

  t.it("Clang backend: partitions, implementation units and transitives", function()
    if build.modules_probe("clang++").backend ~= "clang" then
      t.skip("clang++ does not support the PCM pipeline")
    end
    local root = fixture("clang-partitions")
    make_project(root, string.format(SCRIPT, "clang"), {
      ["src/math-ops.cppm"] = "export module math:ops;\nexport int add(int a, int b) { return a + b; }\n",
      ["src/math.cppm"] = "export module math;\nexport import :ops;\nexport int twice(int x);\n",
      ["src/math.cpp"] = "module math;\nint twice(int x) { return add(x, x); }\n",
      ["src/main.cpp"] = "import math;\n#include <cstdio>\nint main() { std::printf(\"%d\\n\", twice(21)); return 0; }\n",
    })
    build_target(root, "modapp")
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "42")
  end)

  t.it("Clang backend: a corrupted PCM is rebuilt", function()
    if build.modules_probe("clang++").backend ~= "clang" then
      t.skip("clang++ does not support the PCM pipeline")
    end
    local root = fixture("clang-corrupt")
    make_project(root, string.format(SCRIPT, "clang"), {
      ["src/hello.cppm"] = "export module hello;\nexport int greet() { return 7; }\n",
      ["src/main.cpp"] = MAIN,
    })
    build_target(root, "modapp")
    local pcm = util.trim(util.exec_capture("find " .. util.shell_quote(util.join(root, "build"))
      .. " -name '*.pcm' | head -1") or "")
    t.ok(pcm ~= "", "no PCM was produced")
    local file = assert(io.open(pcm, "wb"))
    file:write("corrupted")
    file:close()
    build_target(root, "modapp")
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "7")
  end)

  t.it("Clang backend: independent build configurations", function()
    if build.modules_probe("clang++").backend ~= "clang" then
      t.skip("clang++ does not support the PCM pipeline")
    end
    local root = fixture("clang-modes")
    make_project(root, string.format(SCRIPT, "clang"), {
      ["src/hello.cppm"] = "export module hello;\nexport int greet() { return 5; }\n",
      ["src/main.cpp"] = MAIN,
    })
    build_target(root, "modapp", { mode = "release" })
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "5")
    local project = Project.new(root, "xmake.lua", { mode = "debug" }):load()
    build.build(project, { project:get("modapp") }, {})
    t.eq(util.trim(run_bin(root, "build/bin/modapp") or ""), "5")
  end)

  t.it("Clang backend: circular imports are a clear error", function()
    if build.modules_probe("clang++").backend ~= "clang" then
      t.skip("clang++ does not support the PCM pipeline")
    end
    local root = fixture("clang-circular")
    make_project(root, string.format(SCRIPT, "clang"), {
      ["src/a.cppm"] = "export module a;\nimport b;\nexport int fa();\n",
      ["src/b.cppm"] = "export module b;\nimport a;\nexport int fb();\n",
      ["src/main.cpp"] = "import a;\nint main() { return fa(); }\n",
    })
    t.error_matches(function() build_target(root, "modapp") end,
      "circular C%+%+ module dependency")
  end)
end)
