-- Q12 standalone compiler ABI and direct-backend identity check.
-- Independent of the compiler's own tests: reads the materialized tree and
-- computes the runtime/header signatures through the public compiler module.
--
-- usage: lua5.4 quality/compiler/q12_abi.lua --root=DIR
--          --expect-abi=... --expect-runtime=... --expect-header=...
--          --prev-runtime=... --prev-header=...
--          --json=PATH --md=PATH
local opts = {}
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-root=") then opts.root = a:sub(8)
  elseif a:match("^%-%-expect%-abi=") then opts.abi = a:sub(14)
  elseif a:match("^%-%-expect%-runtime=") then opts.runtime = a:sub(18)
  elseif a:match("^%-%-expect%-header=") then opts.header = a:sub(17)
  elseif a:match("^%-%-prev%-runtime=") then opts.prev_runtime = a:sub(15)
  elseif a:match("^%-%-prev%-header=") then opts.prev_header = a:sub(14)
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
assert(opts.root, "--root required")
assert(opts.abi and opts.runtime and opts.header, "expected ABI/signatures required")

local root = opts.root:gsub("/+$", "")
package.path = root .. "/compiler/src/?.lua;" .. root .. "/compiler/src/?/init.lua;" .. package.path
local sigmod = require("luanc.backend.c.signature")

local function read(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local d = f:read("*a")
  f:close()
  return d
end
local function line_of(path, pattern)
  local d = read(path) or ""
  local n = 0
  for line in (d .. "\n"):gmatch("([^\n]*)\n") do
    n = n + 1
    if line:match(pattern) then return n, line end
  end
  return nil
end

local checks = {}
local function check(name, ok, detail)
  checks[#checks + 1] = { name = name, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-52s %s", ok and "PASS" or "FAIL", name, detail or ""))
end

local emit = "compiler/src/luanc/backend/c/emit.lua"
local rt = root .. "/compiler/src/luanc/backend/c/runtime"
local emit_line, emit_decl = line_of(root .. "/" .. emit, 'M%.DYNABI%s*=')
local rt_line, rt_decl = line_of(rt .. "/luanc_rt.c", '#define%s+LNC_DYNABI')
local emit_abi = emit_decl and emit_decl:match('"([^"]+)"') or nil
local rt_abi = rt_decl and rt_decl:match('"([^"]+)"') or nil
check("emit.lua declares expected ABI", emit_abi == opts.abi,
  string.format("line %s: %s", tostring(emit_line), tostring(emit_abi)))
check("luanc_rt.c declares expected ABI", rt_abi == opts.abi,
  string.format("line %s: %s", tostring(rt_line), tostring(rt_abi)))
check("emit and runtime ABI agree", emit_abi ~= nil and emit_abi == rt_abi,
  tostring(emit_abi) .. " vs " .. tostring(rt_abi))

local ok_sig, runtime_sig, header_sig = pcall(function()
  return sigmod.runtime(rt, sigmod.SOURCES), sigmod.header(rt)
end)
check("signature computation succeeds", ok_sig, tostring(runtime_sig) .. " / " .. tostring(header_sig))
check("runtime signature matches pin", ok_sig and runtime_sig == opts.runtime,
  tostring(runtime_sig) .. " expected " .. opts.runtime)
check("header signature matches pin", ok_sig and header_sig == opts.header,
  tostring(header_sig) .. " expected " .. opts.header)
if opts.prev_runtime then
  check("differs from previous G12.6 standalone signature",
    not ok_sig or (runtime_sig ~= opts.prev_runtime and header_sig ~= opts.prev_header),
    string.format("current %s/%s; previous %s/%s", tostring(runtime_sig), tostring(header_sig),
      opts.prev_runtime, opts.prev_header or "?"))
end
check("differs from Q11 integrated signature",
  not ok_sig or (runtime_sig ~= "e15efcb726b4e995" and header_sig ~= "ce4f032c1d64eb6c"),
  string.format("current %s/%s", tostring(runtime_sig), tostring(header_sig)))

-- Direct backend presence and runtime contract markers.
local x64 = {
  "compiler/src/luanc/backend/x64/init.lua",
  "compiler/src/luanc/backend/x64/asm.lua",
  "compiler/src/luanc/backend/x64/emit.lua",
  "compiler/src/luanc/backend/x64/fastlib.lua",
  "compiler/src/luanc/backend/x64/undump.lua",
}
for _, f in ipairs(x64) do
  local d = read(root .. "/" .. f)
  check("direct x86-64 backend module present: " .. f:match("([^/]+)$"), d ~= nil and #d > 0,
    d and (#d .. " bytes") or "missing")
end
local rtc = read(rt .. "/luanc_rt.c") or ""
local fsl = read(root .. "/compiler/src/luanc/backend/x64/fastlib.lua") or ""
check("runtime declares LNCJIT1 blob format", rtc:find("LNCJIT1", 1, true) ~= nil)
check("runtime maps executable memory with mprotect", rtc:find("mprotect(", 1, true) ~= nil)
local mprotect_rx = rtc:find("mprotect%(mem,%s*maplen,%s*PROT_READ%s*|%s*PROT_EXEC%)") ~= nil
check("runtime final mprotect is R+X (no RWX request)", mprotect_rx,
  "PROT_READ | PROT_EXEC")
check("fast compiler dispatches load/dump/undump", fsl:find('op == "undump"', 1, true) ~= nil
  and fsl:find('op == "dump"', 1, true) ~= nil and fsl:find("run_pipeline", 1, true) ~= nil
  and fsl:find('compile_dispatch', 1, true) ~= nil)
check("runtime supports LUANC_JIT fallback switch", rtc:find('getenv("LUANC_JIT")', 1, true) ~= nil)
local hdr = read(rt .. "/luanc_rt.h") or ""
check("dump declarations present in runtime header",
  hdr:find("lnc_register_dump", 1, true) ~= nil and hdr:find("lnc_dump_function", 1, true) ~= nil)

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
if opts.json then
  local f = assert(io.open(opts.json, "wb"))
  local parts = {}
  for i, c in ipairs(checks) do
    parts[i] = string.format('{"name":"%s","ok":%s,"detail":"%s"}', c.name:gsub('"', '\\"'),
      tostring(c.ok), c.detail:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub("\n", " "))
  end
  f:write(string.format('{"abi":"%s","runtime_sig":"%s","header_sig":"%s","pass":%d,"fail":%d,"checks":[%s]}\n',
    tostring(emit_abi), tostring(runtime_sig), tostring(header_sig), pass, fail, table.concat(parts, ",")))
  f:close()
end
if opts.md then
  local f = assert(io.open(opts.md, "wb"))
  f:write("# Q12 standalone compiler ABI contract\n\n")
  f:write(string.format("- Root: `%s`\n- DYNABI: `%s`\n- Runtime signature: `%s`\n- Header signature: `%s`\n\n",
    root, tostring(emit_abi), tostring(runtime_sig), tostring(header_sig)))
  f:write("| Check | Result | Detail |\n| --- | --- | --- |\n")
  for _, c in ipairs(checks) do
    f:write(string.format("| %s | %s | %s |\n", c.name, c.ok and "PASS" or "FAIL",
      c.detail:gsub("|", "\\|")))
  end
  f:write(string.format("\nResult: **%s** (%d pass, %d fail)\n", fail == 0 and "PASS" or "FAIL", pass, fail))
  f:close()
end
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
