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
package.path = here .. "/?.lua;" .. package.path

local native_build = require("native_build")
local built = native_build.build()
local root, outdir = built.root, built.outdir
local ecli, native, runtime = built.cli, built.luamake, built.runtime
local util = require("luamake.util")
local T = require("support")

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
-- G11.2: no tolerated failure. Every modality must run the full contract with
-- exactly the expected number of checks, exit code 0 and no FAIL line. The
-- run-time `require` search path (the old L-007 limit) is part of the runtime
-- since G6, so a failure there is a real regression, not a documented limit.
local EXPECTED_CHECKS = 22
local function contract(label, env)
  print("\n== contract: " .. label)
  local log = outdir .. "/contract-" .. label:gsub("[^%w]+", "-") .. ".log"
  local cmd = env .. " " .. T.shquote(hostlua) .. " " .. T.shquote(root .. "/tests/luanc_contract.lua")
    .. " > " .. T.shquote(log) .. " 2>&1"
  local ok = T.run(cmd)
  local text = T.readfile(log) or ""
  local failed_checks = {}
  for name in text:gmatch("FAIL%s+([^\n]+)") do
    failed_checks[#failed_checks + 1] = (name:gsub("%s+$", ""))
  end
  local passed, failed = text:match("(%d+) passed, (%d+) failed")
  passed, failed = tonumber(passed), tonumber(failed)
  local count_ok = passed == EXPECTED_CHECKS and failed == 0
  if ok and count_ok and #failed_checks == 0 then
    print(string.format("contract %s: PASS (%d/%d)", label, passed, EXPECTED_CHECKS))
  else
    failures = failures + 1
    print(string.format("contract %s: FAIL (exit %s, %s passed, %s failed%s)",
      label, tostring(ok), tostring(passed), tostring(failed),
      (not count_ok) and ("; expected " .. EXPECTED_CHECKS .. " checks") or ""))
    if #failed_checks > 0 then
      print("  failed: " .. table.concat(failed_checks, ", "))
    end
    local tail = {}
    for line in text:gmatch("[^\n]+") do tail[#tail + 1] = line end
    local from = math.max(1, #tail - 30)
    print("-- last lines of " .. log)
    for index = from, #tail do print("   " .. tail[index]) end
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
-- QA-020: the masked run also sets LUA, the condition under which the G11
-- contract invoked lua5.4 for pkgapp. A native LuaMake must re-execute
-- itself for Lua subprocesses even when LUA names an interpreter.
contract("native, interpreters masked", "PATH=" .. T.shquote(shims) .. ":\"$PATH\""
  .. " LUA=lua5.4"
  .. " LUAMAKE_LAUNCHER=" .. T.shquote(native)
  .. " LUANC_BIN=" .. T.shquote(ecli)
  .. " LUANC_RUNTIME_DIR=" .. T.shquote(runtime)
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"))

-- The Lua launcher of a binary target, executed directly, must run with no
-- interpreter when the build was made by a native LuaMake: it re-executes
-- that binary (--run-script) instead of probing PATH. The probe unsets LUA:
-- an explicit LUA is the documented override for a user or harness that
-- wants to force an interpreter, and a CI job that exports it globally
-- (Quality Lab does) would otherwise make this check press the override
-- instead of testing the artifact's default. The override itself is checked
-- right after.
local probe = outdir .. "/launcher-probe"
T.run("mkdir -p " .. T.shquote(probe))
T.writefile(probe .. "/xmake.lua",
  'target("hello")\n    set_kind("binary")\n    add_files("main.lua")\n')
T.writefile(probe .. "/main.lua", 'print("launcher-ok")\n')
local probe_built = T.run("cd " .. T.shquote(probe) .. " && " .. T.shquote(native) .. " -P . build hello")
local probe_code, probe_out, probe_err = T.capture(
  "cd " .. T.shquote(probe) .. " && env -u LUA PATH=" .. T.shquote(shims) .. ":\"$PATH\" ./build/bin/hello",
  outdir .. "/launcher-probe.out", outdir .. "/launcher-probe.err", outdir .. "/launcher-probe.code")
if probe_built and tonumber(probe_code) == 0 and (probe_out or ""):find("launcher-ok", 1, true) then
  print("launcher probe (no interpreter, LUA unset): PASS")
else
  failures = failures + 1
  print("launcher probe (no interpreter, LUA unset): FAIL (exit " .. tostring(probe_code) .. ")")
  print("  out: " .. tostring(probe_out))
  print("  err: " .. tostring(probe_err))
end
-- Documented override: with LUA set, the launcher must use that interpreter
-- (it is how a harness or a user forces one), so the shim is invoked.
local ov_code, _, ov_err = T.capture(
  "cd " .. T.shquote(probe) .. " && PATH=" .. T.shquote(shims) .. ":\"$PATH\" LUA=lua5.4 ./build/bin/hello",
  outdir .. "/launcher-override.out", outdir .. "/launcher-override.err", outdir .. "/launcher-override.code")
if probe_built and tonumber(ov_code) == 99
  and (ov_err or ""):find("a Lua interpreter was invoked", 1, true) then
  print("launcher override (LUA honored): PASS")
else
  failures = failures + 1
  print("launcher override (LUA honored): FAIL (exit " .. tostring(ov_code) .. ")")
  print("  err: " .. tostring(ov_err))
end

if failures > 0 then
  print(string.format("%d contract run(s) failed", failures))
  os.exit(1)
end
print("all contract runs passed")
