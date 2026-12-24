-- Tests for native (C) builds, incremental compilation, depfiles,
-- parallelism, failure diagnostics and paths with spaces.
local t = require("harness")
local util = require("luamake.util")
local Project = require("luamake.project")
local build = require("luamake.build")
local cache = require("luamake.cache")

local ROOT = t.root or "."
-- Unique per process so parallel interpreter runs never share fixtures.
local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())

local function fixture(name)
  return util.join(ROOT, "build/tests/native/run-" .. RUN_ID, name)
end

local function write(root, rel, content)
  util.write_file(util.join(root, rel), content)
end

local function read(root, rel)
  return util.read_file(util.join(root, rel))
end

local XMAKE = [[
set_project("capp")
set_version("1.0")

option("mode")
    set_default("release")
    set_values("debug", "release")
option_end()

target("mathx")
    set_kind("static")
    add_files("src/mathx.c")
    add_includedirs("src")
    set_outputdir("build/lib")

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("mathx")
    add_includedirs("src")
    set_outputdir("build/bin")
]]

local function make_project(root)
  util.remove_all(root, ROOT)
  write(root, "xmake.lua", XMAKE)
  write(root, "src/mathx.h", [[
#ifndef MATHX_H
#define MATHX_H
int mathx_add(int a, int b);
#endif
]])
  write(root, "src/mathx.c", [[
#include "mathx.h"
int mathx_add(int a, int b) { return a + b; }
]])
  write(root, "src/main.c", [[
#include <stdio.h>
#include "mathx.h"
int main(void) { printf("%d\n", mathx_add(20, 22)); return 0; }
]])
  require("luamake.glob").invalidate()
  return Project.new(root, "xmake.lua"):load()
end

local function build_app(root, opts)
  local project = Project.new(root, "xmake.lua"):load()
  build.build(project, { project:get("app") }, opts or { jobs = 2 })
  return project
end

local function run(root, rel)
  return util.exec_capture("cd " .. util.shell_quote(util.join(root, rel)) .. " 2>&1")
end

local function run_bin(root, rel)
  local out = util.exec_capture(
    "cd " .. util.shell_quote(root) .. " && ./" .. rel .. " 2>&1")
  return util.trim(out or "")
end

-- First bytes of a file. No external "file" command: Termux does not ship one.
local function file_magic(path, size)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read(size or 8)
  f:close()
  return data
end

t.describe("native builds", function()
  local root = fixture("cproject")

  t.it("compiles C sources, archives a static lib and links an executable", function()
    local project = make_project(root)
    build_app(root)
    t.ok(util.exists(util.join(root, "build/lib/libmathx.a")), "static library exists")
    t.ok(util.exists(util.join(root, "build/bin/app")), "executable exists")
    t.eq(run_bin(root, "build/bin/app"), "42")
    local file_type = file_magic(util.join(root, "build/lib/libmathx.a"), 8)
    t.eq(file_type, "!<arch>\n", "ar archive magic")
    file_type = file_magic(util.join(root, "build/bin/app"), 4)
    t.eq(file_type, "\127ELF", "ELF magic")
  end)

  t.it("ignores language standards the reference Xmake does not forward", function()
    local dir = fixture("languages")
    util.remove_all(dir, ROOT)
    write(dir, "xmake.lua", [[
target("app")
    set_kind("binary")
    set_languages("gnu15")
    add_files("main.c")
    set_outputdir("build/bin")
]])
    write(dir, "main.c", "int main(void) { return 0; }\n")
    require("luamake.glob").invalidate()
    local project = Project.new(dir, "xmake.lua"):load()
    build.build(project, { project:get("app") }, {})
    t.ok(util.exists(util.join(dir, "build/bin/app")),
      "an unknown standard name must be ignored, not passed to the compiler")
  end)

  t.it("builds through response files when the command line is long", function()
    local project = make_project(root)
    build.build(project, { project:get("app") }, { jobs = 2, response_threshold = 1 })
    t.eq(run_bin(root, "build/bin/app"), "42")
    local listing = util.exec_capture("find " .. util.shell_quote(util.join(root, "build/.resp"))
      .. " -name '*.rsp' 2>/dev/null | wc -l")
    t.ok((tonumber((listing or "0"):match("%d+")) or 0) > 0, "response files were written")
  end)

  t.it("recompiles when the compiler identity changes", function()
    local root = fixture("compiler-identity")
    util.remove_all(root, ROOT)
    -- Absolute paths: the wrapper runs with the project root as cwd.
    local absolute = util.absolute(root)
    local wrapper = util.join(absolute, "fakecc.sh")
    local version_file = util.join(absolute, "version.txt")
    write(root, "version.txt", "1")
    write(root, "fakecc.sh",
      t.shell_shebang() .. "\n"
      .. "if [ \"$1\" = \"--version\" ]; then echo \"fakecc $(cat " .. version_file .. ")\"; exit 0; fi\n"
      .. "exec cc \"$@\" \"-DFAKE_VERSION=$(cat " .. version_file .. ")\"\n")
    util.exec("chmod +x " .. util.shell_quote(wrapper))
    write(root, "xmake.lua", string.format([[
set_project("identity")
set_toolchains({ cc = %q, cxx = %q, ar = "ar" })
target("app")
    set_kind("binary")
    add_files("src/main.c")
]], wrapper, wrapper))
    write(root, "src/main.c", "int main(void) { return FAKE_VERSION; }\n")
    require("luamake.glob").invalidate()
    build_app(root)
    local function object_hash()
      local list = util.exec_capture("find " .. util.shell_quote(util.join(root, "build"))
        .. " -name '*.o' 2>/dev/null | head -1")
      local path = util.trim(list or "")
      t.ok(path ~= "", "an object file exists")
      return cache.hash(util.read_file(path) or "")
    end
    local first = object_hash()
    write(root, "version.txt", "2")
    build_app(root)
    t.ok(object_hash() ~= first, "the object was rebuilt for the new compiler identity")
  end)

  t.it("exports compile_commands.json with the real commands", function()
    local project = make_project(root)
    build_app(root)
    local data = read(root, "compile_commands.json") or ""
    t.contains(data, "src/main.c")
    t.contains(data, "src/mathx.c")
    t.contains(data, "-Isrc")
    t.contains(data, "-DNDEBUG")
    t.contains(data, util.absolute(root))
    t.not_contains(data, "cd ")
  end)

  t.it("is incremental: a second build runs no tasks", function()
    local project = Project.new(root, "xmake.lua"):load()
    local function mtime(path)
      return util.trim(util.exec_capture("stat -c %y " .. util.shell_quote(path)) or "")
    end
    local exe = util.join(root, "build/bin/app")
    local before = mtime(exe)
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(mtime(exe), before, "executable was not rebuilt")
  end)

  t.it("no-op build leaves cache and compile_commands untouched", function()
    local function mtime(path)
      return util.trim(util.exec_capture("stat -c %y " .. util.shell_quote(path)) or "")
    end
    local cache_path = util.join(root, ".luamake/cache.lua")
    local cc_path = util.join(root, "compile_commands.json")
    local before = { mtime(cache_path), mtime(cc_path) }
    t.ok(util.exists(util.join(root, ".luamake/toolchain.lua")), "toolchain probes are cached")
    local project = Project.new(root, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(mtime(cache_path), before[1], "cache file was not rewritten")
    t.eq(mtime(cc_path), before[2], "compile_commands.json was not rewritten")
  end)

  t.it("rebuilds when a header changes (depfile tracking)", function()
    local cache_before = cache.new(util.join(root, ".luamake/cache.lua"))
    local sig_before = cache_before:get("file:app:src/main.c").sig
    write(root, "src/mathx.h", [[
#ifndef MATHX_H
#define MATHX_H
int mathx_add(int a, int b);
/* header changed */
#endif
]])
    build_app(root)
    local cache_after = cache.new(util.join(root, ".luamake/cache.lua"))
    t.ok(cache_after:get("file:app:src/main.c").sig ~= sig_before, "source signature changed")
    t.eq(run_bin(root, "build/bin/app"), "42")
  end)

  t.it("rebuilds when the implementation changes and relinks", function()
    write(root, "src/mathx.c", [[
#include "mathx.h"
int mathx_add(int a, int b) { return a + b + 1; }
]])
    build_app(root)
    t.eq(run_bin(root, "build/bin/app"), "43")
  end)

  t.it("rebuilds when flags change", function()
    local project = Project.new(root, "xmake.lua"):load()
    project:get("app"):add_defines("EXTRA_FLAG")
    local cache_before = cache.new(util.join(root, ".luamake/cache.lua"))
    local sig_before = cache_before:get("file:app:src/main.c").sig
    build.build(project, { project:get("app") }, { jobs = 2 })
    local cache_after = cache.new(util.join(root, ".luamake/cache.lua"))
    t.ok(cache_after:get("file:app:src/main.c").sig ~= sig_before, "flag change invalidates")
  end)

  t.it("rebuilds when the preprocessing environment changes", function()
    local dir = fixture("environment")
    util.remove_all(dir, ROOT)
    write(dir, "xmake.lua", [[
target("app")
    set_kind("binary")
    add_files("main.c")
    set_outputdir("build/bin")
]])
    write(dir, "main.c", "int main(void) { return 0; }\n")
    require("luamake.glob").invalidate()
    local lua = util.shell_quote(util.interpreter())
    local lm = util.shell_quote(util.absolute(util.join(ROOT, "bin/luamake")))
    local function build_with(env_prefix)
      local ok = util.exec("cd " .. util.shell_quote(dir) .. " && "
        .. env_prefix .. lua .. " " .. lm .. " -P . build >/dev/null 2>&1")
      t.ok(ok, "build succeeds")
    end
    build_with("")
    local cache_path = util.join(dir, ".luamake/cache.lua")
    local sig1 = cache.new(cache_path):get("file:app:main.c").sig
    local extra = util.join(dir, "extra-include")
    util.mkdir_p(extra)
    local env_prefix = "CPATH=" .. util.shell_quote(extra) .. " "
    build_with(env_prefix)
    local sig2 = cache.new(cache_path):get("file:app:main.c").sig
    t.ok(sig2 ~= sig1, "CPATH change invalidates the compile signature")
    local obj = util.trim(util.exec_capture("find " .. util.shell_quote(util.join(dir, "build"))
      .. " -name '*.o' 2>/dev/null | head -1") or "")
    t.ok(obj ~= "", "an object file exists")
    local before = util.exec_capture("stat -c %y " .. util.shell_quote(obj))
    build_with(env_prefix)
    local after = util.exec_capture("stat -c %y " .. util.shell_quote(obj))
    t.eq(before, after, "unchanged environment is up to date")
  end)

  t.it("builds a working shared library", function()
    local shared_root = fixture("shared")
    util.remove_all(shared_root, ROOT)
    write(shared_root, "xmake.lua", [[
target("greet")
    set_kind("shared")
    add_files("greet.c")
    set_outputdir("build/lib")
]])
    write(shared_root, "greet.c", [[
const char *greet(void) { return "hello from .so"; }
]])
    require("luamake.glob").invalidate()
    local project = Project.new(shared_root, "xmake.lua"):load()
    build.build(project, { project:get("greet") }, { jobs = 1 })
    local so = util.join(shared_root, "build/lib/libgreet.so")
    t.ok(util.exists(so), "shared object exists")
    local file_type = file_magic(so, 4)
    t.eq(file_type, "\127ELF", "shared object is ELF")
    -- link a host program against it and run it
    write(shared_root, "main.c", [[
#include <stdio.h>
extern const char *greet(void);
int main(void) { printf("%s\n", greet()); return 0; }
]])
    local ok = util.exec("cd " .. util.shell_quote(shared_root)
      .. " && cc main.c -Lbuild/lib -lgreet -o app")
    t.ok(ok, "host program links against the shared library")
    local out = util.exec_capture("cd " .. util.shell_quote(shared_root)
      .. " && LD_LIBRARY_PATH=build/lib ./app")
    t.eq(util.trim(out or ""), "hello from .so")
  end)

  t.it("builds a mixed C and C++ project", function()
    local mixed_root = fixture("mixed")
    util.remove_all(mixed_root, ROOT)
    write(mixed_root, "xmake.lua", [[
target("app")
    set_kind("binary")
    set_languages("c++17")
    add_files("src/main.cpp", "src/value.c")
    set_outputdir("build/bin")
]])
    write(mixed_root, "src/value.c", "int value(void) { return 42; }\n")
    write(mixed_root, "src/main.cpp", [[
#include <cstdio>
extern "C" int value(void);
int main() { std::printf("%d\n", value()); return 0; }
]])
    require("luamake.glob").invalidate()
    local project = Project.new(mixed_root, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(mixed_root, "build/bin/app"), "42")
  end)

  t.it("supports paths with spaces", function()
    local spaced = fixture("path with spaces")
    make_project(spaced)
    build_app(spaced)
    t.eq(run_bin(spaced, "build/bin/app"), "42")
  end)

  t.it("reports compile errors with the command and output", function()
    local broken = fixture("broken")
    util.remove_all(broken, ROOT)
    write(broken, "xmake.lua", [[
target("broken")
    set_kind("binary")
    add_files("main.c")
]])
    write(broken, "main.c", "int main(void) { this is not C }\n")
    require("luamake.glob").invalidate()
    local project = Project.new(broken, "xmake.lua"):load()
    t.error_matches(function()
      build.build(project, { project:get("broken") }, { jobs = 1 })
    end, "build failed")
  end)

  util.remove_all(fixture(""), ROOT)
end)

t.describe("code generators", function()
  local root = fixture("generator")
  local GENERATOR_XMAKE = [[
set_project("genapp")
set_version("1.0")

target("app")
    set_kind("binary")
    add_files("src/main.c", "build/gen/value.c")
    add_generator("value", {
        inputs = { "gen/value.txt" },
        outputs = { "build/gen/value.c" },
        run = function (ctx)
            local data = io.readfile(ctx.inputs[1])
            io.writefile(ctx.outputs[1], "int value(void) { return " .. data .. "; }\n")
        end,
    })
    set_outputdir("build/bin")
]]

  local function make_generator_project(script)
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", script or GENERATOR_XMAKE)
    write(root, "gen/value.txt", "42")
    write(root, "src/main.c", [[
#include <stdio.h>
int value(void);
int main(void) { printf("%d\n", value()); return 0; }
]])
    require("luamake.glob").invalidate()
    return Project.new(root, "xmake.lua"):load()
  end

  t.it("runs a generator, compiles its output and lists it in compile_commands", function()
    local project = make_generator_project()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(root, "build/bin/app"), "42")
    t.contains(read(root, "build/gen/value.c") or "", "return 42")
    t.contains(read(root, "compile_commands.json") or "", "build/gen/value.c")
  end)

  t.it("regenerates when an input changes", function()
    write(root, "gen/value.txt", "7")
    local project = Project.new(root, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(root, "build/bin/app"), "7")
  end)

  t.it("skips when inputs, command and outputs are unchanged", function()
    local project = Project.new(root, "xmake.lua"):load()
    local before = cache.new(util.join(root, ".luamake/cache.lua")):get("generator:app:value")
    build.build(project, { project:get("app") }, { jobs = 2 })
    local after = cache.new(util.join(root, ".luamake/cache.lua")):get("generator:app:value")
    t.eq(after.sig, before.sig)
    t.eq(after.hashes[1], before.hashes[1])
  end)

  t.it("regenerates when a declared output was deleted", function()
    os.remove(util.join(root, "build/gen/value.c"))
    local project = Project.new(root, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.ok(util.exists(util.join(root, "build/gen/value.c")), "output regenerated")
  end)

  t.it("removes partial outputs when the generator fails", function()
    local failing = [[
set_project("genfail")
target("app")
    set_kind("binary")
    add_files("src/main.c", "build/gen/value.c")
    add_generator("value", {
        outputs = { "build/gen/value.c" },
        run = function (ctx)
            io.writefile(ctx.outputs[1], "broken")
            error("boom")
        end,
    })
]]
    local project = make_generator_project(failing)
    local ok = pcall(function() build.build(project, { project:get("app") }, { jobs = 2 }) end)
    t.not_ok(ok)
    t.not_ok(util.exists(util.join(root, "build/gen/value.c")), "partial output removed")
  end)
end)

t.describe("C++ modules", function()
  local root = fixture("modules")
  local CXX = os.getenv("CXX") or "g++"
  local MODULE_SKIP = build.modules_unavailable_reason(CXX)
  local function require_modules()
    if MODULE_SKIP then
      t.skip("C++ modules unavailable: " .. MODULE_SKIP
        .. "; interpreter " .. (jit and jit.version or _VERSION))
    end
  end
  local MODULE_XMAKE = [[
set_project("modapp")
set_version("1.0")

target("app")
    set_kind("binary")
    set_languages("c++23")
    add_files("src/hello.cppm", "src/main.cpp")
    set_outputdir("build/bin")
]]

  local function make_module_project(interface)
    util.remove_all(root, ROOT)
    write(root, "xmake.lua", MODULE_XMAKE)
    write(root, "src/hello.cppm", interface or [[
export module hello;
export int add(int a, int b) { return a + b; }
]])
    write(root, "src/main.cpp", [[
import hello;
#include <cstdio>
int main() { std::printf("%d\n", add(20, 22)); return 0; }
]])
    require("luamake.glob").invalidate()
    return Project.new(root, "xmake.lua"):load()
  end

  t.it("compiles an interface unit before its importers and links", function()
    require_modules()
    local project = make_module_project()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(root, "build/bin/app"), "42")
    -- The BMI artifact depends on the real backend, not on the compiler name:
    -- Termux ships g++ as a link to Clang.
    if build.modules_backend(CXX) == "gcc" then
      t.ok(util.exists(util.join(root, "gcm.cache/hello.gcm")), "GCC BMI written")
    else
      local pcm = util.trim(util.exec_capture("find " .. util.shell_quote(util.join(root, "build"))
        .. " -name '*.pcm' | head -1") or "")
      t.ok(pcm ~= "", "Clang PCM written")
    end
    t.contains(read(root, "compile_commands.json") or "", "src/hello.cppm")
  end)

  t.it("an importer waits for its interface under parallel builds", function()
    require_modules()
    -- A heavy interface makes the race deterministic: with jobs=2 the
    -- importer used to start while the interface was still compiling and GCC
    -- failed with "failed to read compiled module". gcm.cache is removed by
    -- make_module_project, so no stale BMI can mask it.
    local heavy = {
      "export module hello;",
      "export int add(int a, int b) { return a + b; }",
    }
    for i = 1, 400 do
      heavy[#heavy + 1] = ("export int f%d(int x) { return x + %d; }"):format(i, i)
    end
    local project = make_module_project(table.concat(heavy, "\n"))
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(root, "build/bin/app"), "42")
  end)

  t.it("rebuilds importers when the interface changes", function()
    require_modules()
    make_module_project([[
export module hello;
export int add(int a, int b) { return a - b; }
]])
    local project = Project.new(root, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(root, "build/bin/app"), "-2")
  end)

  t.it("is incremental when nothing changed", function()
    require_modules()
    local project = Project.new(root, "xmake.lua"):load()
    local output = util.join(root, "build/bin/app")
    local before = util.trim(util.exec_capture("stat -c %y " .. util.shell_quote(output)) or "")
    build.build(project, { project:get("app") }, { jobs = 2 })
    local after = util.trim(util.exec_capture("stat -c %y " .. util.shell_quote(output)) or "")
    t.eq(after, before)
  end)
end)

t.describe("external extensions", function()
  t.it("builds a Rust static library through a rule outside the project", function()
    if not util.exec("command -v rustc >/dev/null 2>&1") then
      t.skip("rustc is not installed; platform " .. (jit and jit.os or "unknown")
        .. ", interpreter " .. (jit and jit.version or _VERSION))
    end
    local base = fixture("extension")
    util.remove_all(base, ROOT)
    local shared = util.join(base, "shared")
    local project_dir = util.join(base, "project")
    util.mkdir_p(shared)
    util.mkdir_p(util.join(project_dir, "src"))
    t.ok(util.exec("cp -R "
      .. util.shell_quote(util.join(ROOT, "examples/extensions/rust-c/extensions/rust.lua"))
      .. " " .. util.shell_quote(shared .. "/")), "extension copied outside the project")
    util.write_file(util.join(project_dir, "xmake.lua"), string.format([[
set_project("outside")
includes(%q)
target("app")
    set_kind("binary")
    add_rules("rust.staticlib")
    add_files("src/main.c", "src/fast.rs")
    add_links("dl", "pthread", "m")
    set_outputdir("build/bin")
]], util.absolute(shared) .. "/rust.lua"))
    util.write_file(util.join(project_dir, "src/main.c"),
      "#include <stdio.h>\nint rust_add(int a, int b);\n"
      .. "int main(void) { printf(\"%d\\n\", rust_add(20, 22)); return 0; }\n")
    util.write_file(util.join(project_dir, "src/fast.rs"),
      "#[no_mangle]\npub extern \"C\" fn rust_add(a: i32, b: i32) -> i32 { a + b }\n")
    require("luamake.glob").invalidate()
    local project = Project.new(project_dir, "xmake.lua"):load()
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(project_dir, "build/bin/app"), "42")
  end)

  t.it("builds an external extension that declares a manifest", function()
    local base = fixture("extension-manifest")
    util.remove_all(base, ROOT)
    local shared = util.join(base, "shared")
    local project_dir = util.join(base, "project")
    util.mkdir_p(shared)
    util.mkdir_p(util.join(project_dir, "src"))
    t.ok(util.exec("cp -R "
      .. util.shell_quote(util.join(ROOT, "examples/extensions/luamake-extension/ext/hello.lua"))
      .. " " .. util.shell_quote(shared .. "/")), "extension copied outside the project")
    util.write_file(util.join(project_dir, "xmake.lua"), string.format([[
set_project("manifest")
includes(%q)
target("app")
    set_kind("binary")
    add_rules("acme.hello")
    add_files("src/main.c", "src/greeting.hello")
    set_outputdir("build/bin")
]], util.absolute(shared) .. "/hello.lua"))
    util.write_file(util.join(project_dir, "src/main.c"),
      "#include <stdio.h>\nint hello_value(void);\n"
      .. "int main(void) { printf(\"%d\\n\", hello_value()); return 0; }\n")
    util.write_file(util.join(project_dir, "src/greeting.hello"),
      "int hello_value(void) { return 7; }\n")
    require("luamake.glob").invalidate()
    local project = Project.new(project_dir, "xmake.lua"):load()
    t.ok(project.extensions, "manifest registry attached")
    t.eq(project.extensions:get("acme.hello").version, "1.0.0")
    build.build(project, { project:get("app") }, { jobs = 2 })
    t.eq(run_bin(project_dir, "build/bin/app"), "7")
  end)
end)

t.describe("parallel scheduler", function()
  t.it("overlaps independent processes", function()
    local Scheduler = require("luamake.scheduler")
    local function now_ns()
      local out = util.exec_capture("date +%s%N")
      return tonumber(util.trim(out or "0")) or 0
    end
    -- Calibrate against this machine's process-spawn cost instead of a fixed
    -- wall-clock bound: under QEMU one spawn can cost ~150 ms, while four
    -- 250 ms sleeps still overlap. One task gives the per-task baseline;
    -- four parallel tasks must cost far less than four times it.
    local start = now_ns()
    t.ok(Scheduler.new{ jobs = 1 }:run({ { name = "one", cmd = "sleep 0.25" } }), "baseline task")
    local single = (now_ns() - start) / 1e6
    local tasks = {}
    for i = 1, 4 do
      tasks[i] = { name = "sleep " .. i, cmd = "sleep 0.25" }
    end
    start = now_ns()
    local ok = Scheduler.new{ jobs = 4 }:run(tasks)
    local elapsed = (now_ns() - start) / 1e6
    t.ok(ok, "tasks succeeded")
    -- Serial execution costs roughly 4 x single; real overlap stays well
    -- under it. 2.5x leaves margin for spawn jitter on emulated CPUs.
    t.ok(elapsed < 2.5 * single,
      string.format("4 x 250ms ran in parallel: %.0fms (one: %.0fms)", elapsed, single))
  end)

  t.it("respects the jobs limit", function()
    local Scheduler = require("luamake.scheduler")
    local tasks = {
      { name = "a", cmd = "sleep 0.2" },
      { name = "b", cmd = "sleep 0.2", deps = { 1 } },
    }
    t.ok(Scheduler.new{ jobs = 1 }:run(tasks))
  end)

  t.it("stops dependents of a failed task", function()
    local Scheduler = require("luamake.scheduler")
    local ran = false
    local tasks = {
      { name = "fail", cmd = "exit 3" },
      { name = "dependent", run = function() ran = true end, deps = { 1 } },
    }
    local scheduler = Scheduler.new{ jobs = 2 }
    t.not_ok(scheduler:run(tasks))
    t.not_ok(ran)
    t.eq(#scheduler.errors, 2) -- failed task + skipped dependent
  end)
end)
