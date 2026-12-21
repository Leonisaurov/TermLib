-- G10.3: build LuaMake natively with LuaNC and run the integral contract
-- against the conventional and the native launcher.
--
--   lua5.4 tools/g10_native_contract.lua
--
-- The native binaries are compiled with the LuaNC sources of this checkout:
-- the CLI first (the dynamic runtime needs a compiler at run time), then
-- LuaMake itself in dynamic mode (it loads xmake.lua and its modules at run
-- time). The contract (tests/luanc_contract.lua) is executed three times
-- through the same file and expectations:
--
--   1. conventional: `lua bin/luamake`
--   2. native: LUAMAKE_LAUNCHER=<native luamake>
--   3. native with every Lua interpreter masked: the same run must not
--      depend on one silently after the bootstrap.
--
-- The contract driver itself is still an interpreter (it is the test), so it
-- is launched by absolute path; the mask applies to the processes it starts.

local script = arg and arg[0] or ""
local here = script:match("^(.*)[/\\][^/\\]*$") or "."
local pwd = io.popen("pwd"):read("*l")
if not here:match("^/") then here = (pwd or ".") .. "/" .. here end
local root = here:gsub("[/\\]tools$", "")
if root == here then root = "." end
package.path = here .. "/?.lua;" .. root .. "/compiler/src/?.lua;"
  .. root .. "/compiler/src/?/init.lua;" .. root .. "/compiler/tests/?.lua;" .. package.path

local driver = require("luanc.driver")
local backend = require("luanc.backend.c")
local T = require("support")
local util = require("luamake.util")

local srcdir = root .. "/compiler/src"
local runtime = srcdir .. "/luanc/backend/c/runtime"
-- The runtime directory is normally found relative to the running script
-- (arg[0]); this tool lives in tools/, so state it explicitly.
require("luanc.backend.c.emit").runtime_dir = runtime
local outdir = root .. "/build/native"
assert(T.run("mkdir -p " .. T.shquote(outdir)), "cannot create " .. outdir)

local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({
    root .. "/" .. rel .. ".lua",
    root .. "/" .. rel .. "/init.lua",
    srcdir .. "/" .. rel .. ".lua",
    srcdir .. "/" .. rel .. "/init.lua",
  }) do
    local src = T.readfile(cand)
    if src then return src, "@" .. cand end
  end
  return nil
end

local function build(source, chunkname, output, mode)
  local result = driver.compile_project(source, chunkname, {
    emit = "exe", output = output, optimize = 1, mode = mode,
    read_module = read_module,
    backend = function(lowered, o) return backend.compile(lowered, o) end,
  })
  assert(result.stage == "exe", "LuaNC did not produce an executable for " .. chunkname)
end

-- 1. The LuaNC CLI, native: the compiler the dynamic runtime invokes.
local ecli = outdir .. "/luanc-native"
local cli_source = assert(T.readfile(root .. "/compiler/tools/luanc.lua"))
print("building native LuaNC CLI ...")
local started = os.time()
build(cli_source, "@" .. root .. "/compiler/tools/luanc.lua", ecli, "dynamic")
print(string.format("native CLI: %s (%d s)", ecli, os.time() - started))

-- 2. LuaMake itself, native and dynamic.
local hostsrc = string.format([[
local root = %q
package.path = root .. "/?.lua;" .. root .. "/?/init.lua;" .. (package.path or "")
local ok, err = pcall(function() return require("luamake.init").run(arg) end)
if not ok then io.stderr:write("luamake: ", tostring(err), "\n"); os.exit(1) end
]], root)
local host = outdir .. "/luamake_host.lua"
T.writefile(host, hostsrc)
local native = outdir .. "/luamake-native"
print("building native LuaMake with LuaNC (dynamic mode, -O1) ...")
started = os.time()
build(hostsrc, "@" .. host, native, "dynamic")
print(string.format("native LuaMake: %s (%d s)", native, os.time() - started))

-- 3. Failing interpreter shims for the masked run.
local shims = outdir .. "/no-lua"
T.run("mkdir -p " .. T.shquote(shims))
for _, name in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  T.writefile(shims .. "/" .. name,
    "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\n"
      .. "ps -o args= -p $PPID >&2 2>/dev/null || true\nexit 99\n")
  T.run("chmod +x " .. T.shquote(shims .. "/" .. name))
end

local hostlua = util.trim(util.exec_capture(
  "command -v " .. util.shell_quote(util.interpreter())) or "")
assert(hostlua ~= "", "cannot resolve the interpreter running the contract")

local failures = 0
local function contract(label, env)
  print("\n== contract: " .. label)
  local cmd = env .. " " .. T.shquote(hostlua) .. " " .. T.shquote(root .. "/tests/luanc_contract.lua")
  local ok = T.run(cmd)
  if ok then
    print("contract " .. label .. ": PASS")
  else
    failures = failures + 1
    print("contract " .. label .. ": FAIL")
  end
end

contract("conventional", "")
contract("native", "LUAMAKE_LAUNCHER=" .. T.shquote(native)
  .. " LUANC_BIN=" .. T.shquote(ecli)
  .. " LUANC_RUNTIME_DIR=" .. T.shquote(runtime)
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"))
contract("native with the LuaNC backend", "LUAMAKE_LAUNCHER=" .. T.shquote(native)
  .. " LUAMAKE_FLAGS=" .. T.shquote("--lua-backend=luanc --luanc=" .. T.shquote(ecli))
  .. " LUANC_BIN=" .. T.shquote(ecli)
  .. " LUANC_RUNTIME_DIR=" .. T.shquote(runtime)
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"))
contract("native, interpreters masked", "PATH=" .. T.shquote(shims) .. ":\"$PATH\""
  .. " LUAMAKE_LAUNCHER=" .. T.shquote(native)
  .. " LUANC_BIN=" .. T.shquote(ecli)
  .. " LUANC_RUNTIME_DIR=" .. T.shquote(runtime)
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"))

if failures > 0 then
  print(string.format("%d contract run(s) failed", failures))
  os.exit(1)
end
print("all contract runs passed")
