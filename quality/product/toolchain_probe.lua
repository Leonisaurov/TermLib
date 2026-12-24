-- Independent probe for LuaMake's pure-Lua PATH scan/toolchain resolver.
-- The workflow sets:
--   PROBE_BIN1 and PROBE_BIN2 on PATH (bin2 first, contains a directory
--   named dir-tool), LUA_PATH to the materialized product tree.
local toolchain = require("luamake.toolchain")
local d1 = assert(os.getenv("PROBE_BIN1"))
local d2 = assert(os.getenv("PROBE_BIN2"))
local function q(s) return "'" .. tostring(s):gsub("'", "'\\''") .. "'" end
os.execute("mkdir -p " .. q(d1) .. " " .. q(d2 .. "/dir-tool"))
local function write(p, d, ex)
  local f = assert(io.open(p, "wb")); f:write(d); f:close()
  if ex then os.execute("chmod +x " .. q(p)) end
end
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-44s %s", ok and "PASS" or "FAIL", id, detail or ""))
end

-- A directory named dir-tool in bin2 must be skipped; bin1's executable wins.
write(d1 .. "/dir-tool", "#!/bin/sh\nexit 0\n", true)
write(d1 .. "/probe-gcc", "#!/bin/sh\nexit 0\n", true)
write(d1 .. "/probe-g++", "#!/bin/sh\nexit 0\n", true)
write(d1 .. "/probe-ar", "#!/bin/sh\nexit 0\n", true)

local picked = toolchain.which("dir-tool")
check("which.skips-directory-candidate", picked == d1 .. "/dir-tool", tostring(picked))
check("which.finds-executable-on-path", toolchain.which("probe-gcc") == d1 .. "/probe-gcc",
  tostring(toolchain.which("probe-gcc")))
check("which.missing-bare-name-is-nil", toolchain.which("no-such-binary-xyz") == nil, "nil")
local ok, cross = pcall(toolchain.cross, "probe")
check("cross.resolves-prefixed-toolchain",
  ok and type(cross) == "table" and cross.cc == d1 .. "/probe-gcc"
  and cross.cxx == d1 .. "/probe-g++" and cross.ar == d1 .. "/probe-ar",
  ok and tostring(cross.cc) or tostring(cross))
check("host.os-reported", type(toolchain.os()) == "string" and #toolchain.os() > 0, tostring(toolchain.os()))
check("host.arch-reported", type(toolchain.arch()) == "string" and #toolchain.arch() > 0, tostring(toolchain.arch()))
local okr, spec = pcall(toolchain.resolve, nil, nil)
check("resolve.returns-toolchain-spec",
  okr and type(spec) == "table" and type(spec.cc) == "string" and #spec.cc > 0,
  okr and tostring(spec.cc) or tostring(spec))

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
