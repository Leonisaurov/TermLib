-- Adapted from tests/luanc_contract.lua of the main TermLib repository
-- (vendored at a pinned commit, see vendor/LUAMAKE_PROVENANCE.md): the same
-- fixtures and assertions, with one delta in cli() so the CLI under test can
-- be either the reference launcher or a native LuaMake executable.
-- It drives the real CLI (bin/luamake) through every capability a native
-- LuaMake must keep working: loading xmake.lua with includes and hooks,
-- build, run, test, install/uninstall, packages, dependency resolution and
-- incremental builds. Run it with any interpreter of the matrix:
--
--   lua tests/luanc_contract.lua
--   luajit tests/luanc_contract.lua
--
-- Exits 0 only when every check passes; each check prints PASS/FAIL with the
-- command output tail on failure. Nothing here requires LuaNC to exist: it is
-- the runtime contract, so the compiler agent can run the same file before
-- and after a backend change and compare.

local script = arg and arg[0] or "tests/luanc_contract.lua"
local dir = script:match("^(.*)[/\\][^/\\]*$") or "."
local root = dir:gsub("[/\\]tests$", "")
if root == dir or root == "" then root = "." end
package.path = root .. "/?.lua;" .. root .. "/src/?.lua;" .. root .. "/src/?/init.lua;" .. package.path

local util = require("luamake.util")
-- Commands run with the fixture as their working directory: the launcher
-- path must not be relative to it.
root = util.absolute(root)

local RUN_ID = tostring({}):match("0x(%x+)") or tostring(os.time())
local WORK = util.join(root, "build/tests/luanc-contract", "run-" .. RUN_ID)
local PROJECT = util.join(WORK, "project")
local PREFIX = util.join(WORK, "prefix")

local passed, failed = 0, 0

local function check(name, condition, detail)
  if condition then
    passed = passed + 1
    print("PASS " .. name)
  else
    failed = failed + 1
    print("FAIL " .. name .. (detail and ("\n  " .. tostring(detail):gsub("\n", "\n  ")) or ""))
  end
end

local function write(rel, content)
  util.write_file(util.join(PROJECT, rel), content)
end

-- The CLI is invoked through one shell; append the exit code so a failure is
-- distinguishable from a successful command with empty output.
-- LuaNC delta: when LUANC_CONTRACT_CLI names a native LuaMake executable it
-- is invoked directly; otherwise the reference launcher (a Lua interpreter
-- plus bin/luamake) is used, exactly as in the original contract.
local function cli(args, dir_)
  local native = os.getenv("LUANC_CONTRACT_CLI")
  local launcher = native and util.shell_quote(native)
    or (util.shell_quote(util.interpreter()) .. " " .. util.shell_quote(root .. "/bin/luamake"))
  local cmd = "cd " .. util.shell_quote(dir_ or PROJECT) .. " && "
    .. launcher
    .. " -P " .. util.shell_quote(dir_ or PROJECT) .. " " .. args
    .. " 2>&1; echo __EXIT__:$?"
  local out = util.exec_capture(cmd) or ""
  local code = tonumber(out:match("__EXIT__:(%d+)%s*$") or "-1")
  out = out:gsub("__EXIT__:%d+%s*$", "")
  return code, out
end

local function tail(text, n)
  text = tostring(text or "")
  if #text <= n then return text end
  return "..." .. text:sub(-n)
end

-- ---------------------------------------------------------------------------
-- fixture: a real C project with an included subproject, an on_config hook,
-- a runnable binary and a registered test
-- ---------------------------------------------------------------------------
util.remove_all(WORK, root)
util.mkdir_p(PROJECT)

write("lib/xmake.lua", [[
target("helper")
    set_kind("static")
    add_files("helper.c")
    add_includedirs(".", {public = true})
]])

write("lib/helper.c", [[
int helper_add(int a, int b) { return a + b; }
]])

write("lib/helper.h", [[
#ifndef HELPER_H
#define HELPER_H
int helper_add(int a, int b);
#endif
]])

write("src/main.c", [[
#include <stdio.h>
#include "helper.h"

#ifndef HOOKED
#error "the on_config hook did not run"
#endif

int main(int argc, char **argv) {
    const char *name = argc > 1 ? argv[1] : "world";
    printf("hello %s (%d)\n", name, helper_add(20, 22));
    return 0;
}
]])

write("xmake.lua", [[
set_project("contract")
set_version("0.1.0")
includes("lib")

option("greeting")
    set_default("hello")
option_end()

target("app")
    set_kind("binary")
    add_files("src/main.c")
    add_deps("helper")
    add_includedirs("lib", {public = true})
    set_runargs("world")
    on_config(function (target)
        target:add("defines", "HOOKED")
    end)
    after_build(function (target)
        os.mkdir("build/stamp")
        io.writefile("build/stamp/built", "yes")
    end)

add_tests("smoke", "./build/bin/app contract")
]])

require("luamake.glob").invalidate()

-- 1. load: includes and hooks are evaluated, both targets exist
local code, out = cli("list")
check("xmake.lua loads with includes", code == 0, tail(out, 1200))
check("included target is visible", out:find("helper", 1, true) ~= nil, tail(out, 1200))
check("root target is visible", out:find("app", 1, true) ~= nil, tail(out, 1200))

-- 2. build: the hook define must reach the compiler (the C file #errors without it)
code, out = cli("build")
check("build succeeds", code == 0, tail(out, 2000))
check("binary exists", util.exists(util.join(PROJECT, "build/bin/app")), "build/bin/app missing")
check("after_build hook ran", util.exists(util.join(PROJECT, "build/stamp/built")))
check("static dependency built", util.exists(util.join(PROJECT, "build/lib/libhelper.a")),
  "build/lib/libhelper.a missing")

-- 3. run
code, out = cli("run app")
check("run succeeds", code == 0, tail(out, 1200))
check("run output", out:find("hello world (42)", 1, true) ~= nil, tail(out, 1200))

-- 4. test: the registered command runs in the project root
code, out = cli("test")
check("registered test passes", code == 0, tail(out, 1200))

-- 5. install / uninstall outside the checkout
code, out = cli("install " .. util.shell_quote(PREFIX))
local installed = util.join(PREFIX, "bin/app")
check("install succeeds", code == 0, tail(out, 1200))
check("installed binary", util.exists(installed), installed .. " missing")
if util.exists(installed) then
  local ok = util.exec(util.shell_quote(installed) .. " installed >/dev/null")
  check("installed binary runs", ok, "the installed binary failed")
end
code, out = cli("uninstall " .. util.shell_quote(PREFIX))
check("uninstall succeeds", code == 0, tail(out, 1200))
check("uninstall removed the binary", not util.exists(installed), installed .. " still exists")

-- 6. incremental: a no-op rebuild keeps the object bytes and the artifact
local objdir = util.join(PROJECT, "build/lib/obj")
local function object_digest()
  local files = util.is_dir(objdir) and util.list_files(objdir) or {}
  table.sort(files)
  local cache = require("luamake.cache")
  local h = {}
  for _, file in ipairs(files) do h[#h + 1] = file .. ":" .. cache.hash(util.read_file(file) or "") end
  return table.concat(h, "|")
end
local before = object_digest()
code, out = cli("build")
check("second build succeeds", code == 0, tail(out, 1200))
check("second build is incremental", object_digest() == before, "object files changed on a no-op build")

-- ---------------------------------------------------------------------------
-- 7. packages and dependency resolution: bar depends on foo, both local
-- ---------------------------------------------------------------------------
local repo = util.join(PROJECT, "repo")
local function pkg(name, version, deps)
  local base = util.join(repo, "packages", name, version)
  local deps_lua = deps and string.format(', deps = { %q }', deps) or ""
  util.write_file(util.join(base, "luamake.pkg"),
    "return { name = " .. string.format("%q", name) .. ", version = "
    .. string.format("%q", version) .. ", includedirs = { \"src\" }" .. deps_lua .. " }\n")
  util.write_file(util.join(base, "src", name .. ".lua"),
    "return " .. string.format("%q", name .. "-" .. version) .. "\n")
end
pkg("foo", "1.0.0")
pkg("bar", "2.0.0", "foo >=1.0")

write("pkgapp/main.lua", [[
local bar = require("bar")
local foo = require("foo")
print("packages " .. bar .. " " .. foo)
]])
write("xmake.lua", (util.read_file(util.join(PROJECT, "xmake.lua")) or "") .. [[

add_requires("bar >=1.0")
add_repositories("repo")

target("pkgapp")
    set_kind("binary")
    add_files("pkgapp/main.lua")
    add_packages("bar")
]])
require("luamake.glob").invalidate()

code, out = cli("build pkgapp")
check("package build succeeds", code == 0, tail(out, 2000))
check("dependency closure resolved", util.exists(util.join(PROJECT, ".luamake/packages/foo-1.0.0"))
  and util.exists(util.join(PROJECT, ".luamake/packages/bar-2.0.0")), tail(out, 2000))
check("lockfile written", util.exists(util.join(PROJECT, "luamake.lock")))
code, out = cli("run pkgapp")
check("package app runs", code == 0, tail(out, 1200))
check("package modules load", out:find("packages bar-2.0.0 foo-1.0.0", 1, true) ~= nil, tail(out, 1200))

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
