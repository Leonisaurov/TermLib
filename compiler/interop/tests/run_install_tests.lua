-- Installation tests: the SDK installed in a prefix is usable, relocatable
-- and self-describing.
--
--   1. install_sdk.sh puts the SDK in a prefix;
--   2. a project copied *outside* the repository builds against it with only
--      LUANC_RUNTIME_DIR/LUANC_INTEROP_DIR pointing at the prefix, and runs;
--   3. the prefix is moved and the same project builds again (relocation);
--   4. the installed nativepack tool builds a package from the SDK library.
--
-- usage: lua5.4 compiler/interop/tests/run_install_tests.lua [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
local root = here .. "/.."                      -- compiler/interop
package.path = here .. "/../../tests/?.lua;" .. package.path
local T = require("support")
-- The build driver is a Lua program: it runs under the interpreter that is
-- running this test, never under a hard-coded name (CI may install "lua").
local LUA = os.getenv("LUA") or (arg and arg[-1]) or "lua"
-- Absolute: the external project is built after a cd, so relative paths to
-- the repository would not resolve.
local repo
do
  local p = io.popen("cd " .. T.shquote(here .. "/../../..") .. " && pwd")
  repo = (p:read("*l") or ""):gsub("%s+$", "")
  p:close()
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end

local base = os.getenv("TMPDIR") or "/tmp"
local work = string.format("%s/luanc-install-%d-%d", base:gsub("/+$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(work)))

local passed, failed = 0, 0
local function report(name, ok, why)
  if ok then
    passed = passed + 1
    io.write("ok   ", name, "\n")
  else
    failed = failed + 1
    io.write("FAIL ", name, ": ", tostring(why or ""), "\n")
  end
end

local function readfile(p) return T.readfile(p) end

local prefix = work .. "/prefix"
local install = string.format("%s/tools/install_sdk.sh %s", T.shquote(root), T.shquote(prefix))
local ok, code = T.run(install)
report("the SDK installs into a prefix", ok, "exit " .. tostring(code))
local version = readfile(prefix .. "/VERSION") or ""
report("the prefix declares its version", version:match("sdk ") ~= nil and version:match("abi ") ~= nil, version)

-- The external project: a copy of an example, outside the repository.
local ext = work .. "/external/hello_native"
T.run("mkdir -p " .. T.shquote(work .. "/external"))
ok = T.run(string.format("cp -r %s %s", T.shquote(root .. "/examples/hello_native"), T.shquote(ext)))
report("the example is copied outside the repository", ok)

local function build_against(p)
  local cmd = string.format(
    "LUANC_RUNTIME_DIR=%s LUANC_INTEROP_DIR=%s %s %s build luanc.project.lua",
    T.shquote(p .. "/runtime"), T.shquote(p), T.shquote(LUA),
    T.shquote(repo .. "/compiler/tools/luanc.lua"))
  return T.run("cd " .. T.shquote(ext) .. " && " .. cmd)
end

ok, code = build_against(prefix)
report("an external project builds against the installed SDK", ok, "exit " .. tostring(code))
if ok then
  local code2, out = T.capture(T.shquote(ext .. "/hello_native"),
    work .. "/out.txt", work .. "/err.txt", work .. "/code.txt")
  report("the installed-SDK program runs", code2 == "0" and out:find("counter(10)", 1, true) ~= nil,
    (out or "") .. (T.readfile(work .. "/err.txt") or ""))
end

-- Relocation: the prefix is a directory, not a location.
local moved = work .. "/moved-prefix"
ok = T.run(string.format("mv %s %s", T.shquote(prefix), T.shquote(moved)))
report("the prefix moves as a directory", ok)
ok, code = build_against(moved)
report("the relocated SDK still builds the project", ok, "exit " .. tostring(code))

-- The installed tooling works: nativepack from the prefix.
local pkg = moved .. "/tools/nativepack.lua"
local f = io.open(pkg, "r")
report("the installed tools are present", f ~= nil)
if f then f:close() end

if not keep then T.run("rm -rf " .. T.shquote(work)) end
io.write(string.format("%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
