-- Q13 remediation candidate ABI, architecture and backend contract probe.
-- Independent of the candidate's own test runner: reads the materialized
-- snapshot and computes runtime/header signatures through its public module.
--
-- usage: lua5.4 quality/compiler/q13_abi.lua --root=DIR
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
  local f = io.open(path, "rb"); if not f then return nil end
  local d = f:read("*a"); f:close(); return d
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
  print(string.format("%-4s %-56s %s", ok and "PASS" or "FAIL", name, detail or ""))
end
local function note(name, detail)
  checks[#checks + 1] = { name = name, note = true, detail = detail or "" }
  print(string.format("INFO %-56s %s", name, detail or ""))
end

local emit_rel = "compiler/src/luanc/backend/c/emit.lua"
local rt = root .. "/compiler/src/luanc/backend/c/runtime"
local emit_line, emit_decl = line_of(root .. "/" .. emit_rel, 'M%.DYNABI%s*=')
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
  check("differs from Q12 previous signature",
    not ok_sig or (runtime_sig ~= opts.prev_runtime and header_sig ~= opts.prev_header),
    string.format("current %s/%s; previous %s/%s", tostring(runtime_sig), tostring(header_sig),
      opts.prev_runtime, opts.prev_header or "?"))
end
check("differs from Q11 integrated signature",
  not ok_sig or (runtime_sig ~= "e15efcb726b4e995" and header_sig ~= "ce4f032c1d64eb6c"),
  string.format("current %s/%s", tostring(runtime_sig), tostring(header_sig)))

local arch_modules = {
  "compiler/src/luanc/backend/x64/init.lua",
  "compiler/src/luanc/backend/x64/asm.lua",
  "compiler/src/luanc/backend/x64/emit.lua",
  "compiler/src/luanc/backend/x64/fastlib.lua",
  "compiler/src/luanc/backend/x64/undump.lua",
  "compiler/src/luanc/backend/arm64/init.lua",
  "compiler/src/luanc/backend/arm64/asm.lua",
  "compiler/src/luanc/backend/arm64/emit.lua",
  "compiler/src/luanc/backend/arm64/fastlib.lua",
}
for _, f in ipairs(arch_modules) do
  local d = read(root .. "/" .. f)
  check("backend module present: " .. f:match("backend/([^/]+/[^/]+)$"), d ~= nil and #d > 0,
    d and (#d .. " bytes") or "missing")
end

local rtc = read(rt .. "/luanc_rt.c") or ""
local arm = read(root .. "/compiler/src/luanc/backend/arm64/emit.lua") or ""
local x64 = read(root .. "/compiler/src/luanc/backend/x64/emit.lua") or ""
local fastlib = read(root .. "/compiler/src/luanc/backend/x64/fastlib.lua") or ""
check("runtime declares LNCJIT1 container", rtc:find("LNCJIT1", 1, true) ~= nil)
check("runtime rejects blob versions other than 3", rtc:find("version != 3", 1, true) ~= nil,
  "LNCJIT1 v3 parser")
check("runtime validates 72-byte descriptors",
  rtc:find("entry_desc + 72", 1, true) ~= nil, "entry descriptor boundary check")
check("runtime covers x86-64 and AArch64 JIT guards",
  rtc:find("__x86_64__", 1, true) ~= nil and rtc:find("__aarch64__", 1, true) ~= nil,
  "LNC_JIT defined for both archs")
check("runtime has both architecture identities",
  rtc:find("lnc-fastlib-x64-2", 1, true) ~= nil and rtc:find("lnc-fastlib-arm64-1", 1, true) ~= nil,
  "x64/arm64 fastlib keys")
check("x64 emitter emits LNCJIT1 blobs", x64:find("LNCJIT1", 1, true) ~= nil)
check("arm64 emitter emits LNCJIT1 blobs", arm:find("LNCJIT1", 1, true) ~= nil)
check("arm64 emitter computes metadata descriptors", arm:find("entry_desc", 1, true) ~= nil)
check("runtime maps final executable memory R+X only",
  rtc:find("mprotect%(mem,%s*maplen,%s*PROT_READ%s*|%s*PROT_EXEC%)") ~= nil)
check("runtime has no PROT_WRITE|PROT_EXEC combination",
  rtc:find("PROT_WRITE%s*|%s*PROT_EXEC") == nil)
check("AArch64 instruction cache synchronization present",
  rtc:find("__builtin___clear_cache", 1, true) ~= nil)
check("chunk cache default budget is 16 MiB",
  rtc:find("LNC_CACHE_DEFAULT_BUDGET %(16ULL %* 1024ULL %* 1024ULL%)") ~= nil
  and rtc:find('getenv("LUANC_DYNCACHE_BUDGET")', 1, true) ~= nil)
check("budget zero disables persistent chunk caching", rtc:find("if %(budget == 0%) return 0;") ~= nil)
check("format dispatch present in fast compiler",
  fastlib:find('op == "undump"', 1, true) ~= nil
  and fastlib:find('op == "dump"', 1, true) ~= nil
  and fastlib:find("run_pipeline", 1, true) ~= nil)
check("runtime supports LUANC_JIT fallback switch",
  rtc:find('getenv("LUANC_JIT")', 1, true) ~= nil)
check("sanitizer function check confined to JIT call wrapper",
  rtc:find('no_sanitize%("function"%)') ~= nil
  and rtc:find("lnc_call_lua%(cl%.f%.lfn", 1, true) ~= nil,
  "no_sanitize(\"function\") wrapper around indirect JIT entry")
local no_sanitize_count = 0
for _ in rtc:gmatch("no_sanitize") do no_sanitize_count = no_sanitize_count + 1 end
check("single no_sanitize annotation in runtime source", no_sanitize_count == 1,
  tostring(no_sanitize_count) .. " occurrence(s)")
note("sanitizer.coverage-caveat",
  "internal fastlib build strips LUANC_CFLAGS for its own translation unit; host runtime/helpers and JIT harness remain sanitized; documented for Q13")
note("static.close-state-head-read",
  "source review notes lnc_jit_closestate still evaluates head->kind after the free loop; security acceptance depends on Q13 sanitizer execution, not this note")

local pass, fail, notes = 0, 0, 0
for _, c in ipairs(checks) do
  if c.note then notes = notes + 1 elseif c.ok then pass = pass + 1 else fail = fail + 1 end
end
local function esc(s) return tostring(s):gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", " ") end
if opts.json then
  local parts = {}
  for i, c in ipairs(checks) do
    parts[i] = string.format('{"name":"%s","ok":%s,"note":%s,"detail":"%s"}',
      esc(c.name), tostring(c.ok == true), tostring(c.note == true), esc(c.detail))
  end
  local f = assert(io.open(opts.json, "wb"))
  f:write(string.format('{"abi":"%s","runtime_sig":"%s","header_sig":"%s","summary":{"total":%d,"pass":%d,"fail":%d,"notes":%d},"checks":[%s]}\n',
    esc(emit_abi), esc(runtime_sig), esc(header_sig), #checks, pass, fail, notes, table.concat(parts, ",")))
  f:close()
end
if opts.md then
  local f = assert(io.open(opts.md, "wb"))
  f:write("# Q13 remediation candidate ABI contract\n\n")
  f:write(string.format("- Root: `%s`\n- DYNABI: `%s`\n- Runtime signature: `%s`\n- Header signature: `%s`\n",
    root, tostring(emit_abi), tostring(runtime_sig), tostring(header_sig)))
  f:write(string.format("- Result: **%d checks, %d pass, %d fail, %d notes**\n\n", #checks, pass, fail, notes))
  f:write("| Status | Check | Detail |\n| --- | --- | --- |\n")
  for _, c in ipairs(checks) do
    f:write(string.format("| %s | %s | %s |\n", c.note and "INFO" or (c.ok and "PASS" or "FAIL"),
      c.name, tostring(c.detail):gsub("|", "\\|")))
  end
  f:close()
end
print(string.format("\n%d checks, %d pass, %d fail, %d notes", #checks, pass, fail, notes))
os.exit(fail == 0 and 0 or 1)
