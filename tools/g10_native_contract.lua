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
-- Two checks need a run-time `require` search path, which LuaNC's runtime
-- deliberately does not provide (L-007). They are the documented limit of the
-- plain native backend; the LuaNC backend run resolves the same requires
-- statically. Any other failing check still fails this tool.
local KNOWN_NATIVE_LIMIT = {
  ["package app runs"] = true,
  ["package modules load"] = true,
}
local function contract(label, env, allow_known)
  print("\n== contract: " .. label)
  local log = outdir .. "/contract-" .. label:gsub("[^%w]+", "-") .. ".log"
  local cmd = env .. " " .. T.shquote(hostlua) .. " " .. T.shquote(root .. "/tests/luanc_contract.lua")
    .. " > " .. T.shquote(log) .. " 2>&1"
  local ok = T.run(cmd)
  local text = T.readfile(log) or ""
  local unexpected, known = {}, 0
  for name in text:gmatch("FAIL%s+([^\n]+)") do
    name = name:gsub("%s+$", "")
    if allow_known and KNOWN_NATIVE_LIMIT[name] then
      known = known + 1
    else
      unexpected[#unexpected + 1] = name
    end
  end
  if ok or (allow_known and #unexpected == 0 and known > 0) then
    print("contract " .. label .. ": PASS"
      .. ((not ok) and " (only the documented LuaNC search-path limit failed)" or ""))
  else
    failures = failures + 1
    print("contract " .. label .. ": FAIL"
      .. (#unexpected > 0 and (" (" .. table.concat(unexpected, ", ") .. ")") or ""))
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
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"), true)
contract("native with the LuaNC backend", "LUAMAKE_LAUNCHER=" .. T.shquote(native)
  .. " LUAMAKE_FLAGS=" .. T.shquote("--lua-backend=luanc --luanc=" .. T.shquote(ecli))
  .. " LUANC_BIN=" .. T.shquote(ecli)
  .. " LUANC_RUNTIME_DIR=" .. T.shquote(runtime)
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"))
contract("native, interpreters masked", "PATH=" .. T.shquote(shims) .. ":\"$PATH\""
  .. " LUAMAKE_LAUNCHER=" .. T.shquote(native)
  .. " LUANC_BIN=" .. T.shquote(ecli)
  .. " LUANC_RUNTIME_DIR=" .. T.shquote(runtime)
  .. " LUANC_DYNCACHE=" .. T.shquote(outdir .. "/dyncache"), true)

if failures > 0 then
  print(string.format("%d contract run(s) failed", failures))
  os.exit(1)
end
print("all contract runs passed")
