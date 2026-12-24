-- Q13 sanitizer triage matrix: separates direct JIT, C-toolchain fallback,
-- cache refusal, budget-0 memory-only, GC-stressed lifecycle and an
-- unsanitized control on the same runner. Preserves raw stdout/stderr for
-- every condition and never converts a sanitizer diagnostic into a pass.
--
-- usage: lua5.4 quality/security/q13_sanitizer_triage.lua --json=PATH --md=PATH
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { timeout = 240 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  end
end
opts.json = opts.json or (lab.quality .. "/reports/q13-sanitizer-triage.json")
opts.md = opts.md or (lab.quality .. "/reports/q13-sanitizer-triage.md")
local stem = opts.json:gsub("%.json$", "")
local root = lab.luanc
local work = lab.workdir("q13-sanitizer-triage")
lab.scratch = work
lab.mkdirp(work .. "/build")
lab.mkdirp(work .. "/home")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-48s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok and true or false
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function q(s) return lab.shquote(s) end
local function one(s) return tostring(s or ""):gsub("[\r\n]+", " | "):sub(1, 360) end
local function sanitizer_report(err)
  for _, marker in ipairs({ "AddressSanitizer", "UndefinedBehaviorSanitizer",
    "LeakSanitizer", "runtime error:" }) do
    if (err or ""):find(marker, 1, true) then return marker end
  end
  return nil
end

local runtime = root .. "/compiler/src/luanc/backend/c/runtime"
local function base_env(cache, xdg, extra)
  local env = table.concat({
    "HOME=" .. q(work .. "/home"),
    "TMPDIR=" .. q(work .. "/build"),
    "XDG_CACHE_HOME=" .. q(xdg),
    "LUANC_DYNCACHE=" .. q(cache),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(root .. "/compiler/tools/luanc.lua")),
  }, " ")
  if extra and extra ~= "" then env = env .. " " .. extra end
  return env
end

local flags = os.getenv("LUANC_CFLAGS") or ""
local cc = os.getenv("CC") or "cc"
check("env.sanitizer-flags", flags:find("sanitize", 1, true) ~= nil,
  string.format("CC=%s LUANC_CFLAGS=%s", cc, flags))

local function run_case(tag, src, expected, env_extra, compile_env)
  local exe, cerr = lab.compile(src, { level = 1, mode = "dynamic",
    outdir = work .. "/build", timeout = 300, env = compile_env })
  if not check(tag .. ".compile", exe ~= nil and exe ~= "", one(cerr or exe)) then
    return nil
  end
  local cache, xdg = work .. "/cache-" .. tag, work .. "/xdg-" .. tag
  local rc, out, err = lab.exec("env " .. base_env(cache, xdg, env_extra) ..
    " timeout -k 5 " .. opts.timeout .. " " .. q(exe), { timeout = opts.timeout + 30 })
  local report = sanitizer_report(err)
  write(stem .. "-" .. tag .. "-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  local match = rc == 0 and out == expected and report == nil
  check(tag .. ".expected-output-no-sanitizer", match,
    string.format("rc=%d match=%s sanitizer=%s out=%q err=%q", rc,
      tostring(out == expected), tostring(report), one(out), one(err)))
  return match
end

-- 1. Minimal direct-JIT host (Q12 SEC-007 reproducer).
local jit_src = work .. "/triage_host.lua"
write(jit_src, [==[
local loadd = load
local function run(s, ...)
  local f, e = loadd(s)
  if not f then return "err:" .. type(e) end
  return f(...)
end
local g1 = "G = (G or 0) + 1; return G"
print("step1", run(g1), G); io.flush()
local counter = run("local n = 0; return function() n = n + 1; return n end")
print("step2", type(counter)); io.flush()
print("step3", counter(), counter()); io.flush()
print("step4", run("return 42")); io.flush()
]==])
local expected_jit = table.concat({
  "step1\t1\t1", "step2\tfunction", "step3\t1\t2", "step4\t42",
}, "\n") .. "\n"
run_case("direct-jit", jit_src, expected_jit, "")

-- 2. External C-toolchain fallback (LUANC_JIT=0).
run_case("fallback", jit_src, expected_jit, "LUANC_JIT=0")

-- 3. Cache refusal host (never enters persistent cache path).
local perm_src = work .. "/triage_perm_host.lua"
write(perm_src, [==[
local done = false
local f, e = load(function()
  if done then return nil end
  done = true
  return "return 1"
end, "=triage-perm")
print("load", f == nil, type(e) == "string")
io.flush()
]==])
local perm_expected = "load\ttrue\ttrue\n"
local open_cache = work .. "/open-cache"
lab.mkdirp(open_cache)
os.execute("chmod 777 " .. q(open_cache))
local p_exe, p_err = lab.compile(perm_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = 300 })
if check("cache-refusal.compile", p_exe ~= nil and p_exe ~= "", one(p_err or p_exe)) then
  local xdg = work .. "/xdg-open"
  local rc, out, err = lab.exec("env " .. base_env(open_cache, xdg) ..
    " timeout -k 5 " .. opts.timeout .. " " .. q(p_exe), { timeout = opts.timeout + 30 })
  local report = sanitizer_report(err)
  write(stem .. "-cache-refusal-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  check("cache-refusal.expected-output-no-sanitizer",
    rc == 0 and out == perm_expected and report == nil,
    string.format("rc=%d match=%s sanitizer=%s out=%q err=%q", rc,
      tostring(out == perm_expected), tostring(report), one(out), one(err)))
end

-- 4. Budget 0 memory-only host: close and direct JIT paths with no persisted
--    chunk cache.
local mem_src = work .. "/triage_memory_only.lua"
write(mem_src, [==[
local loadd = load
local keep = {}
for i = 1, 40 do
  local f = assert(loadd("return function(x) return x + " .. i .. " end"))()
  keep[#keep + 1] = f
  assert(f(1) == i + 1)
  if i % 10 == 0 then collectgarbage("collect") end
end
print("memory-only", #keep, keep[1](2), keep[#keep](3))
]==])
local mem_expected = "memory-only\t40\t3\t43\n"
run_case("budget-zero", mem_src, mem_expected, "LUANC_DYNCACHE_BUDGET=0")

-- 5. GC-stressed repeated lifecycle under memory-only budget.
local life_src = work .. "/triage_lifecycle.lua"
write(life_src, [==[
local loadd = load
local sum = 0
for i = 1, 200 do
  local f = assert(loadd("return function(x) return x * 2 + 1 end"))()
  sum = sum + f(i)
  if i % 10 == 0 then collectgarbage("collect") end
end
collectgarbage("collect"); collectgarbage("collect")
print("lifecycle", sum)
]==])
-- sum_{i=1..200} (2i+1) = 2*20100 + 200 = 40400
local life_expected = "lifecycle\t40400\n"
run_case("lifecycle-gcstress", life_src, life_expected,
  "LUANC_DYNCACHE_BUDGET=0 LUANC_GCSTRESS=50")

-- 6. Binary chunk roundtrip host.
local bin_src = work .. "/triage_binary.lua"
write(bin_src, [==[
local loadd = load
local maker = assert(loadd("return function(x) return x * 3 end"))()
local dumped = assert(string.dump(maker))
local loaded = assert(loadd(dumped, "=dump", "b"))
print("binary", loaded(14))
]==])
run_case("binary-roundtrip", bin_src, "binary\t42\n", "")

-- 7. Unsanitized control on the same runner: same minimal host compiled and
--    run with CC=cc and sanitizer flags/variables removed.
local control_env = "-u LUANC_CFLAGS -u ASAN_OPTIONS -u UBSAN_OPTIONS CC=cc"
local ctrl_exe, ctrl_err = lab.compile(jit_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = 300, env = control_env })
if check("control.compile", ctrl_exe ~= nil and ctrl_exe ~= "", one(ctrl_err or ctrl_exe)) then
  local rc, out, err = lab.exec("env -u LUANC_CFLAGS -u ASAN_OPTIONS -u UBSAN_OPTIONS -u CC " ..
    base_env(work .. "/cache-control", work .. "/xdg-control") ..
    " timeout -k 5 " .. opts.timeout .. " " .. q(ctrl_exe), { timeout = opts.timeout + 30 })
  write(stem .. "-control-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  check("control.unsanitized-expected-output",
    rc == 0 and out == expected_jit and sanitizer_report(err) == nil,
    string.format("rc=%d match=%s out=%q err=%q", rc, tostring(out == expected_jit),
      one(out), one(err)))
end

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
write(opts.json, json.encode({
  pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  sanitizer = { cc = cc, flags = flags },
  summary = { total = #checks, pass = pass, fail = fail }, checks = checks,
}) .. "\n")
local md = { "# Q13 sanitizer triage: direct JIT, fallback, lifecycle, control", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Compiler: `%s`; `LUANC_CFLAGS=%s`", cc, flags),
  string.format("- Result: **%d checks, %d pass, %d fail**", #checks, pass, fail), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("|", "\\|"):sub(1, 320))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
