-- Focused sanitizer triage probe for Native Dynamic (SEC-007 evidence).
-- Separates the direct x86-64 JIT path from the external C-toolchain fallback
-- (LUANC_JIT=0) and records an unsanitized baseline on the same runner.
-- Runs only in CI (compiles executables); preserves exact stdout/stderr tails.
--
-- usage: lua5.4 quality/security/sanitizer_triage.lua --json=PATH --md=PATH
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = {}
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  end
end
opts.timeout = opts.timeout or 240
opts.json = opts.json or (lab.quality .. "/reports/sanitizer-triage.json")
opts.md = opts.md or (lab.quality .. "/reports/sanitizer-triage.md")

local root = lab.luanc
local work = lab.workdir("sanitizer-triage")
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
local function one(s) return tostring(s or ""):gsub("[\r\n]+", " | "):sub(1, 320) end

local src = work .. "/triage_host.lua"
write(src, [==[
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
local expected = table.concat({
  "step1\t1\t1",
  "step2\tfunction",
  "step3\t1\t2",
  "step4\t42",
}, "\n") .. "\n"
local runtime = root .. "/compiler/src/luanc/backend/c/runtime"
local function base_env(cache, xdg)
  return table.concat({
    "HOME=" .. q(work .. "/home"), "TMPDIR=" .. q(work .. "/build"),
    "XDG_CACHE_HOME=" .. q(xdg), "LUANC_DYNCACHE=" .. q(cache),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(root .. "/compiler/tools/luanc.lua")),
  }, " ")
end

local flags = os.getenv("LUANC_CFLAGS") or ""
local cc = os.getenv("CC") or "cc"
check("env.sanitizer-flags", flags:find("sanitize", 1, true) ~= nil,
  string.format("CC=%s LUANC_CFLAGS=%s", cc, flags))

-- 1. Sanitized host, direct JIT path (default, LUANC_JIT unset).
local jit_exe, jit_err = lab.compile(src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = 300 })
if check("jit-sanitized.compile", jit_exe ~= nil and jit_exe ~= "", one(jit_err or jit_exe)) then
  local rc, out, err = lab.exec("env " .. base_env(work .. "/cache-jit", work .. "/xdg-jit") ..
    " timeout -k 5 " .. opts.timeout .. " " .. q(jit_exe), { timeout = opts.timeout + 30 })
  write(opts.json:gsub("%.json$", "") .. "-jit-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  check("jit-sanitized.expected-output", rc == 0 and out == expected,
    string.format("rc=%d match=%s out=%q err=%q", rc, tostring(out == expected),
      one(out), one(err)))
end

-- 2. Sanitized host, external C-toolchain fallback (LUANC_JIT=0).
local fb_exe, fb_err = lab.compile(src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = 300 })
if check("fallback-sanitized.compile", fb_exe ~= nil and fb_exe ~= "", one(fb_err or fb_exe)) then
  local rc, out, err = lab.exec("env LUANC_JIT=0 " ..
    base_env(work .. "/cache-fallback", work .. "/xdg-fallback") ..
    " timeout -k 5 " .. opts.timeout .. " " .. q(fb_exe), { timeout = opts.timeout + 30 })
  write(opts.json:gsub("%.json$", "") .. "-fallback-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  check("fallback-sanitized.expected-output", rc == 0 and out == expected,
    string.format("rc=%d match=%s out=%q err=%q", rc, tostring(out == expected),
      one(out), one(err)))
end

-- 3. Same host compiled without sanitizer flags on the same runner (control).
local plain_exe, plain_err = lab.compile(src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = 300,
  env = "-u LUANC_CFLAGS -u ASAN_OPTIONS -u UBSAN_OPTIONS CC=cc" })
if check("control-unsanitized.compile", plain_exe ~= nil and plain_exe ~= "", one(plain_err or plain_exe)) then
  local rc, out, err = lab.exec("env -u LUANC_CFLAGS -u ASAN_OPTIONS -u UBSAN_OPTIONS -u CC " ..
    base_env(work .. "/cache-control", work .. "/xdg-control") ..
    " timeout -k 5 " .. opts.timeout .. " " .. q(plain_exe), { timeout = opts.timeout + 30 })
  write(opts.json:gsub("%.json$", "") .. "-control-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  check("control-unsanitized.expected-output", rc == 0 and out == expected,
    string.format("rc=%d match=%s out=%q err=%q", rc, tostring(out == expected),
      one(out), one(err)))
end

-- 4. Sanitized cache-refusal host that never enters the JIT path: isolates a
--    runtime/state-close issue from JIT code emission/call paths.
local perm_src = work .. "/triage_perm_host.lua"
write(perm_src, [==[
local loadd = load
local f, e = loadd("return 1", "=triage-perm")
print("load", f == nil, type(e) == "string")
io.flush()
]==])
local perm_exe, perm_err = lab.compile(perm_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = 300 })
if check("perm-sanitized.compile", perm_exe ~= nil and perm_exe ~= "", one(perm_err or perm_exe)) then
  local open_cache = work .. "/open-cache"
  lab.mkdirp(open_cache)
  lab.exec("chmod 777 " .. q(open_cache))
  local rc, out, err = lab.exec("env " .. base_env(open_cache, work .. "/xdg-open") ..
    " timeout -k 5 60 " .. q(perm_exe), { timeout = 90 })
  write(opts.json:gsub("%.json$", "") .. "-perm-raw.txt",
    string.format("rc=%d\n--stdout--\n%s\n--stderr--\n%s\n", rc, out or "", err or ""))
  check("perm-sanitized.expected-output", rc == 0 and out == "load\ttrue\ttrue\n",
    string.format("rc=%d match=%s out=%q err=%q", rc, tostring(out == "load\ttrue\ttrue\n"),
      one(out), one(err)))
end

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
write(opts.json, json.encode({ pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  sanitizer = { cc = cc, flags = flags },
  summary = { total = #checks, pass = pass, fail = fail }, checks = checks }) .. "\n")
local md = { "# Sanitizer triage: Native Dynamic direct JIT vs C fallback", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Compiler: `%s`; `LUANC_CFLAGS=%s`", cc, flags),
  string.format("- Result: **%d checks, %d pass, %d fail**", #checks, pass, fail), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("|", "\\|"):sub(1, 300))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
