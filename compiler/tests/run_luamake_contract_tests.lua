-- LuaMake functional contract, native (G6.2).
--
-- Runs the 22-check contract from the main repository (vendored, adapted
-- only in how the CLI is launched) twice: with the reference LuaMake on PUC
-- Lua, and with a LuaMake compiled by LuaNC.  The native run invokes no Lua
-- interpreter: the CLI is a native executable and LUA (used by LuaMake to
-- run Lua targets) is the `luanc-run` launcher of the native CLI.
--
-- Linux only for now.
--
-- usage: lua5.4 compiler/tests/run_luamake_contract_tests.lua [--keep]

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
if here:sub(1, 1) ~= "/" then
  local pwd = io.popen("pwd"):read("*l")
  here = (pwd or ".") .. "/" .. here
end
package.path = here .. "/?.lua;" .. here .. "/../src/?.lua;" .. here .. "/../src/?/init.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")

local uname = io.popen("uname -s 2>/dev/null")
local system = uname and uname:read("*l") or nil
if uname then uname:close() end
if system ~= "Linux" then
  print("LuaMake contract test skipped on this platform (" .. tostring(system) .. "); Linux is the validated one")
  os.exit(0)
end

local vendor = here .. "/vendor"
local ref = os.getenv("LUA") or "lua5.4"
local refexe = ref
do
  local p = io.popen("command -v " .. T.shquote(ref) .. " 2>/dev/null")
  if p then
    local line = p:read("*l")
    p:close()
    if line and #line > 0 then refexe = line end
  end
end

local base = os.getenv("TMPDIR") or "/tmp"
local workdir = string.format("%s/luanc-contract-%d-%d", base:gsub("/$", ""), os.time(), math.random(1, 1000000))
assert(T.run("mkdir -p " .. T.shquote(workdir)), "cannot create " .. workdir)

local passed, failed = 0, 0
local function fail(name, msg)
  failed = failed + 1
  io.write(string.format("FAIL %-34s %s\n", name, msg))
end
local function ok(name)
  passed = passed + 1
  io.write(string.format("ok   %s\n", name))
end

local function read_module_from(root)
  return function(name)
    local rel = name:gsub("%.", "/")
    for _, cand in ipairs({ root .. "/" .. rel .. ".lua", root .. "/" .. rel .. "/init.lua" }) do
      local src = T.readfile(cand)
      if src then return src, "@" .. cand end
    end
    return nil
  end
end

-- Failing interpreter shims (see G5.1).
local shimdir = workdir .. "/no-lua"
T.run("mkdir -p " .. T.shquote(shimdir))
for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  T.writefile(shimdir .. "/" .. n,
    "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
  T.run("chmod +x " .. T.shquote(shimdir .. "/" .. n))
end

-- One private copy of the vendored tree per run (the contract writes under
-- <root>/build and <root>/bin may be shadowed by a launcher).
local function make_tree(tag)
  local tree = workdir .. "/" .. tag
  T.run("mkdir -p " .. T.shquote(tree))
  T.run(string.format("cp -a %s/. %s/", T.shquote(vendor), T.shquote(tree)))
  T.run(string.format("cp %s %s/tests/luamake_contract.lua",
    T.shquote(here .. "/luamake_contract.lua"), T.shquote(tree)))
  return tree
end

local function contract_summary(out)
  return (out or ""):match("(%d+ passed, %d+ failed)")
end

local function contract_passes(out)
  local list = {}
  for line in (out or ""):gmatch("[^\n]+") do
    if line:match("^PASS ") then list[#list + 1] = line end
  end
  return list
end

-- Reference: the contract on PUC Lua with the reference launcher.
local tree_ref = make_tree("tree-ref")
local cref, oref = T.capture(
  string.format("cd %s && %s tests/luamake_contract.lua", T.shquote(tree_ref), T.shquote(refexe)),
  workdir .. "/ref.out", workdir .. "/ref.err", workdir .. "/ref.code")
if cref == "0" and contract_summary(oref) == "22 passed, 0 failed" then
  ok("reference LuaMake passes the contract (22)")
else
  fail("reference contract", string.format("exit %s: %s", T.exit_label(cref),
    (contract_summary(oref) or (oref or ""):sub(-400))))
end

-- Native: build the CLI, the LuaMake executable and the luanc-run launcher.
local ecli = workdir .. "/luanc-native"
local eluamake = workdir .. "/luamake-native"
local buildok, builderr = pcall(function()
  local function build(source, chunkname, output, mode, root)
    local r = driver.compile_project(source, chunkname, {
      emit = "exe", output = output, optimize = 1, mode = mode,
      read_module = read_module_from(root),
      backend = function(lowered, o) return backend.compile(lowered, o) end,
    })
    assert(r.stage == "exe", "no executable from " .. chunkname)
  end
  build(assert(T.readfile(here .. "/../tools/luanc.lua")), "@" .. here .. "/../tools/luanc.lua", ecli, nil, here .. "/../src")
  local tree = make_tree("tree-native-src")
  local hostsrc = string.format([[
local root = %q
if package.path then
  package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. package.path
end
local ok, err = pcall(function() return require("luamake.init").run(arg) end)
if not ok then io.stderr:write("luamake: ", tostring(err), "\n"); os.exit(1) end
]], tree)
  build(hostsrc, "@" .. workdir .. "/luamake_host.lua", eluamake, "dynamic", tree)
end)
if not buildok then
  fail("build-native", tostring(builderr):gsub("\n.*$", ""))
end

-- The launcher: the single-executable form of `luanc run` that LuaMake can
-- quote as one command name (G6.1).
local launcher = workdir .. "/bin/luanc-run"
T.run("mkdir -p " .. T.shquote(workdir .. "/bin"))
T.writefile(launcher, string.format(
  "#!/bin/sh\nexec %s run \"$@\"\n", T.shquote(ecli)))
T.run("chmod +x " .. T.shquote(launcher))

if buildok then
  local tree_nat = make_tree("tree-native")
  local env = string.format(
    "PATH=%s:\"$PATH\" LUANC_CONTRACT_CLI=%s LUA=%s LUANC_BIN=%s LUANC_RUNTIME_DIR=%s LUANC_DYNCACHE=%s ",
    T.shquote(shimdir), T.shquote(eluamake), T.shquote(launcher), T.shquote(ecli),
    T.shquote(here .. "/../src/luanc/backend/c/runtime"), T.shquote(workdir .. "/dyncache"))
  local cnat, onat = T.capture(
    string.format("cd %s && %s%s tests/luamake_contract.lua", T.shquote(tree_nat), env, T.shquote(refexe)),
    workdir .. "/nat.out", workdir .. "/nat.err", workdir .. "/nat.code")
  if cnat == "0" and contract_summary(onat) == "22 passed, 0 failed" then
    ok("native LuaMake passes the contract (22)")
  else
    fail("native contract", string.format("exit %s: %s", T.exit_label(cnat),
      (contract_summary(onat) or (onat or ""):sub(-600))))
  end
  -- The same checks, one by one.
  local pr, pn = contract_passes(oref), contract_passes(onat)
  local same = #pr == #pn
  if same then
    for i = 1, #pr do if pr[i] ~= pn[i] then same = false break end end
  end
  if same and #pr > 0 then ok("the same checks pass in both modes")
  else fail("check parity", string.format("reference %d, native %d", #pr, #pn)) end
end

local keep = false
for _, a in ipairs(arg or {}) do if a == "--keep" then keep = true end end
if not keep then T.run("rm -rf " .. T.shquote(workdir)) end
io.write(string.format("\n%d passed, %d failed\n", passed, failed))
os.exit(failed == 0 and 0 or 1)
