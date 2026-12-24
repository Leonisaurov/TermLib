-- Q13 independent Native Dynamic runtime matrix:
--   * semantic output matches PUC across default, budget 0, tiny budget,
--     bounded mid budget, fallback (LUANC_JIT=0) and cache-refusal hosts;
--   * cache persistence: LNCJIT1 blobs + hash sidecars, zero files under
--     budget 0/tiny, bounded allocated bytes under a small budget, corrupt
--     blob rejected and rebuilt;
--   * lifecycle/close: repeated loads, GC, coroutine-held closures, errors,
--     readers, envs and binary round-trip; runs under sanitizers too.
--
-- usage: lua5.4 quality/compiler/q13_runtime_matrix.lua
--          [--json=PATH] [--md=PATH] [--timeout=SECONDS]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { timeout = 300 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/q13-runtime-matrix.json")
opts.md = opts.md or (lab.quality .. "/reports/q13-runtime-matrix.md")
local work = lab.workdir("q13-runtime")
lab.scratch = work
lab.mkdirp(work .. "/build")

local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-52s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok
end
local function note(id, detail)
  checks[#checks + 1] = { id = id, note = true, detail = detail or "" }
  print(string.format("INFO %-52s %s", id, detail or ""))
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function q(s) return lab.shquote(s) end
local function stat_mode(path)
  local rc, out = lab.exec("stat -c %a " .. q(path) .. " 2>/dev/null")
  return rc == 0 and (out or ""):gsub("%s+$", "") or nil
end

local host = work .. "/runtime_host.lua"
write(host, [==[
local loadd = load
local function show(...)
  local n = select("#", ...)
  local t = {}
  for i = 1, n do
    local v = select(i, ...)
    if type(v) == "table" then t[i] = "table"
    elseif type(v) == "function" then t[i] = "function"
    elseif type(v) == "boolean" then t[i] = tostring(v)
    else t[i] = tostring(v) end
  end
  print(table.concat(t, "\t"))
end
local sum = 0
for i = 1, 6 do
  local f = assert(loadd("return function(x) return x + " .. i .. " end"))()
  sum = sum + f(1)
  collectgarbage("collect")
end
show("sum", sum)
local f = assert(loadd("return function(x) coroutine.yield(x); return x * 2 end"))()
local co = coroutine.create(function() return f(21) end)
local a, b = coroutine.resume(co)
local c, d = coroutine.resume(co)
show("coro", a, b, c, d)
PROBE_GLOBAL = 5
local g = assert(loadd("return function() PROBE_GLOBAL = PROBE_GLOBAL + 1; return PROBE_GLOBAL end"))()
show("global", g(), g(), PROBE_GLOBAL)
local env = { V = 40 }
local e = assert(loadd("return V + 2", "=env", "t", env))
show("env", e(), env.V)
local parts = { "return ", "6 * 7" }
local ri = 0
local rf = assert(loadd(function() ri = ri + 1; return parts[ri] end))
show("reader", rf())
local maker = assert(loadd("return function(x) return x * 3 end"))()
local dumped = assert(string.dump(maker))
local loaded = assert(loadd(dumped, "=dump", "b"))
show("dump", loaded(14))
local bad, berr = loadd("return +(")
show("syntax", bad == nil, type(berr) == "string")
local errf = assert(loadd("error({code = 7}, 0)"))
local ok, obj = pcall(errf)
show("error", ok, type(obj) == "table" and obj.code or "missing")
for i = 1, 5 do
  local y = assert(loadd("return " .. i .. " * 2"))()
  assert(y == i * 2)
end
collectgarbage("collect"); collectgarbage("collect")
show("done", true)
]==])

local ref_rc, ref_out, ref_err = lab.reference_run(host, { timeout = 60 })
check("reference.puc-runs", ref_rc == 0 and #ref_out > 0,
  string.format("rc=%d bytes=%d err=%s", ref_rc, #ref_out,
    (ref_err or ""):gsub("%s+", " "):sub(1, 120)))

local exe, cerr = lab.compile(host, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout })
if not check("dynamic.compile", exe ~= nil and exe ~= "", tostring(cerr or ""):gsub("%s+", " "):sub(1, 240)) then
  local f = assert(io.open(opts.json, "wb")); f:write(json.encode({ checks = checks }) .. "\n"); f:close()
  os.exit(1)
end

local runtime = lab.luanc .. "/compiler/src/luanc/backend/c/runtime"
local budget_src = work .. "/budget_host.lua"
write(budget_src, [==[
local sum = 0
for i = 1, 200 do
  local f = assert(load("return " .. i .. " * 3"))
  sum = sum + f()
end
collectgarbage("collect")
print("budget", sum)
]==])
local budget_exe, budget_cerr = lab.compile(budget_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout })
local budget_ref_rc, budget_ref_out = lab.reference_run(budget_src, { timeout = 60 })
if not check("budget-host.compile", budget_exe ~= nil and budget_exe ~= "" and budget_ref_rc == 0,
  string.format("%s ref_rc=%d", tostring(budget_cerr or budget_exe):gsub("%s+", " "):sub(1, 160), budget_ref_rc)) then
  budget_exe = nil
end
local function env_for(tag, extra)
  local base = work .. "/" .. tag
  local cache, xdg, home, build = base .. "/cache", base .. "/xdg", base .. "/home", base .. "/build"
  lab.mkdirp(cache); lab.mkdirp(xdg); lab.mkdirp(home); lab.mkdirp(build)
  local env = table.concat({
    "HOME=" .. q(home),
    "TMPDIR=" .. q(build),
    "XDG_CACHE_HOME=" .. q(xdg),
    "LUANC_DYNCACHE=" .. q(cache),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(lab.luanc .. "/compiler/tools/luanc.lua")),
  }, " ")
  if extra and extra ~= "" then env = env .. " " .. extra end
  return env, base, cache, xdg
end
local function cache_stats(cache)
  local rc, list = lab.exec("find " .. q(cache) .. " -type f 2>/dev/null")
  local files, blobs, elf, hashes, tmp, other = 0, 0, 0, 0, 0, 0
  for path in (list or ""):gmatch("[^\n]+") do
    files = files + 1
    local base = path:match("([^/]+)$") or path
    local data = read(path) or ""
    if base:match("%.hash$") then hashes = hashes + 1
    elseif data:sub(1, 8) == "LNCJIT1\0" then blobs = blobs + 1
    elseif data:sub(1, 4) == "\127ELF" then elf = elf + 1
    elseif base:find("tmp%-") then tmp = tmp + 1
    else other = other + 1 end
  end
  local _, alloc = lab.exec("du -s -B1 " .. q(cache) .. " 2>/dev/null")
  local bytes = tonumber((alloc or ""):match("^(%d+)")) or 0
  return { files = files, blobs = blobs, elf = elf, hashes = hashes,
    tmp = tmp, other = other, allocated_bytes = bytes }
end
local function run_prog(prog, env, timeout)
  local rc, out, err = lab.exec("env " .. env .. " timeout -k 5 " .. (timeout or opts.timeout) .. " " .. q(prog),
    { timeout = (timeout or opts.timeout) + 30 })
  return rc, out or "", err or ""
end
local function run_host(env, timeout)
  return run_prog(exe, env, timeout)
end
local function looks_sanitized(err)
  return (err or ""):find("AddressSanitizer", 1, true) ~= nil
    or (err or ""):find("UndefinedBehaviorSanitizer", 1, true) ~= nil
    or (err or ""):find("runtime error:", 1, true) ~= nil
end

local reports = {}
local function record_case(tag, extra, timeout, base_tag)
  local env, base, cache, xdg = env_for(base_tag or tag, extra)
  local rc, out, err = run_host(env, timeout)
  local stats = cache_stats(cache)
  reports[tag] = {
    rc = rc, matches_puc = (rc == 0 and out == ref_out),
    sanitizer = looks_sanitized(err), stderr_tail = err:sub(-400),
    stdout_bytes = #out, cache = stats,
  }
  return rc, out, err, stats, env, base, cache, xdg
end
local function report_pass(tag, rc, out, err, stats, condition, detail)
  local ok = condition and rc == 0 and out == ref_out and not looks_sanitized(err)
  return check(tag, ok, string.format("rc=%d match_puc=%s sanitizer=%s %s err=%q", rc,
    tostring(out == ref_out), tostring(looks_sanitized(err)), detail or "",
    (err or ""):gsub("%s+", " "):sub(1, 120)))
end

-- 1. Default cache: LNCJIT1 blobs + hashes, no ELF/other/tmp.
local rc1, out1, err1, st1, env1, base1, cache1, xdg1 = record_case("default-cold")
report_pass("default.cold-matches-puc", rc1, out1, err1, st1,
  st1.blobs > 0 and st1.elf == 0 and st1.other == 0 and st1.tmp == 0 and st1.hashes >= st1.blobs,
  string.format("files=%d blobs=%d hash=%d elf=%d tmp=%d other=%d bytes=%d", st1.files,
    st1.blobs, st1.hashes, st1.elf, st1.tmp, st1.other, st1.allocated_bytes))
local rc1w, out1w, err1w, st1w = record_case("default-warm", nil, nil, "default-cold")
report_pass("default.warm-reuses-cache", rc1w, out1w, err1w, st1w,
  st1w.files == st1.files and st1w.blobs == st1.blobs,
  string.format("files=%d->%d blobs=%d->%d", st1.files, st1w.files, st1.blobs, st1w.blobs))

-- 2. Budget 0: memory-only chunks, zero persistent chunk cache files.
local rc2, out2, err2, st2 = record_case("budget-zero", "LUANC_DYNCACHE_BUDGET=0")
report_pass("budget0.memory-only", rc2, out2, err2, st2,
  st2.files == 0, string.format("files=%d bytes=%d", st2.files, st2.allocated_bytes))
local rc2w, out2w, err2w, st2w = record_case("budget-zero-warm", "LUANC_DYNCACHE_BUDGET=0", nil, "budget-zero")
report_pass("budget0.warm-memory-only", rc2w, out2w, err2w, st2w,
  st2w.files == 0, string.format("files=%d bytes=%d", st2w.files, st2w.allocated_bytes))

-- 3. Tiny budget 1024: nothing fits, no persistence, semantics intact.
local rc3, out3, err3, st3 = record_case("budget-tiny", "LUANC_DYNCACHE_BUDGET=1024")
report_pass("budget-tiny.admission-rejects", rc3, out3, err3, st3,
  st3.files == 0, string.format("files=%d bytes=%d", st3.files, st3.allocated_bytes))

-- 4. Mid budget 64 KiB with 200 unique chunks: admitted subset stays within
--    the budget, semantics intact (cold and warm).
local mid_budget = 65536
if budget_exe then
  local function run_budget(tag, extra, base_tag)
    local env, base, cache, xdg = env_for(base_tag or tag, extra)
    local rc, out, err = run_prog(budget_exe, env)
    local stats = cache_stats(cache)
    reports[tag] = { rc = rc, matches_puc = (rc == 0 and out == budget_ref_out),
      sanitizer = looks_sanitized(err), stderr_tail = err:sub(-400),
      stdout_bytes = #out, cache = stats }
    return rc, out, err, stats
  end
  local rc4, out4, err4, st4 = run_budget("budget-mid", "LUANC_DYNCACHE_BUDGET=65536")
  check("budget-mid.bounded-storage",
    rc4 == 0 and out4 == budget_ref_out and not looks_sanitized(err4)
    and st4.files > 0 and st4.allocated_bytes <= mid_budget + 16384,
    string.format("rc=%d match=%s files=%d blobs=%d bytes=%d budget=%d sanitizer=%s", rc4,
      tostring(out4 == budget_ref_out), st4.files, st4.blobs, st4.allocated_bytes,
      mid_budget, tostring(looks_sanitized(err4))))
  local rc4w, out4w, err4w, st4w = run_budget("budget-mid-warm", "LUANC_DYNCACHE_BUDGET=65536", "budget-mid")
  check("budget-mid.warm-semantics",
    rc4w == 0 and out4w == budget_ref_out and not looks_sanitized(err4w)
    and st4w.allocated_bytes <= mid_budget + 16384,
    string.format("rc=%d match=%s files=%d bytes=%d budget=%d sanitizer=%s", rc4w,
      tostring(out4w == budget_ref_out), st4w.files, st4w.allocated_bytes,
      mid_budget, tostring(looks_sanitized(err4w))))
end

-- 5. External C-toolchain fallback (LUANC_JIT=0): ELF cache, output exact.
local rc5, out5, err5, st5 = record_case("fallback", "LUANC_JIT=0")
report_pass("fallback.cold-matches-puc", rc5, out5, err5, st5,
  st5.elf > 0 and st5.blobs == 0,
  string.format("files=%d elf=%d blobs=%d bytes=%d", st5.files, st5.elf, st5.blobs, st5.allocated_bytes))
local rc5w, out5w, err5w, st5w = record_case("fallback-warm", "LUANC_JIT=0", nil, "fallback")
report_pass("fallback.warm-matches-puc", rc5w, out5w, err5w, st5w,
  st5w.elf == st5.elf and st5w.files == st5.files,
  string.format("files=%d->%d elf=%d->%d", st5.files, st5w.files, st5.elf, st5w.elf))

-- 6. Cache refusal: a world-writable dynamic cache directory must be
--    refused (load reports the privacy error); no files are written into it.
local refusal_src = work .. "/refusal_host.lua"
write(refusal_src, [[
local done = false
local f, e = load(function()
  if done then return nil end
  done = true
  return "return 1"
end, "=refusal-perm")
print("load", f == nil, type(e) == "string",
  (type(e) == "string" and e:find("not private", 1, true) ~= nil) or false)
]])
local refusal_exe, refusal_err = lab.compile(refusal_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout })
if check("cache-refusal.compile", refusal_exe ~= nil and refusal_exe ~= "",
  tostring(refusal_err or ""):gsub("%s+", " "):sub(1, 200)) then
  local open_base = work .. "/cache-refusal-open"
  local open_cache, open_xdg = open_base .. "/cache", open_base .. "/xdg"
  lab.mkdirp(open_cache); lab.mkdirp(open_base .. "/home"); lab.mkdirp(open_base .. "/build")
  os.execute("chmod 777 " .. q(open_cache))
  local open_env = table.concat({
    "HOME=" .. q(open_base .. "/home"), "TMPDIR=" .. q(open_base .. "/build"),
    "XDG_CACHE_HOME=" .. q(open_xdg), "LUANC_DYNCACHE=" .. q(open_cache),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(lab.luanc .. "/compiler/tools/luanc.lua")),
  }, " ")
  local rc6b, out6b, err6b = lab.exec("env " .. open_env .. " timeout -k 5 " .. opts.timeout .. " " .. q(refusal_exe),
    { timeout = opts.timeout + 30 })
  local st6b = cache_stats(open_cache)
  local match6 = rc6b == 0 and out6b == "load\ttrue\ttrue\ttrue\n"
  reports["cache-refusal"] = { rc = rc6b, matches_puc = match6,
    sanitizer = looks_sanitized(err6b), stderr_tail = err6b:sub(-400),
    stdout_bytes = #out6b, cache = st6b }
  check("cache-refusal.world-writable-refused",
    match6 and st6b.files == 0 and stat_mode(open_cache) == "777" and not looks_sanitized(err6b),
    string.format("rc=%d match=%s mode=%s files=%d sanitizer=%s out=%q err=%q", rc6b,
      tostring(match6), tostring(stat_mode(open_cache)), st6b.files,
      tostring(looks_sanitized(err6b)), (out6b or ""):gsub("%s+$", ""):sub(1, 80),
      (err6b or ""):gsub("%s+", " "):sub(1, 120)))
end

-- 7. Corrupt cached blob is rejected and rebuilt byte-identically.
local corrupt_env, corrupt_base, corrupt_cache = env_for("cache-corrupt", nil)
local initial_rc, initial_out, initial_err = run_host(corrupt_env)
local corrupt_blob = nil
local p = io.popen("find " .. q(corrupt_cache) .. " -name '*.so' 2>/dev/null | head -1")
if p then corrupt_blob = p:read("*l"); p:close() end
if corrupt_blob and corrupt_blob ~= "" then
  local orig = read(corrupt_blob)
  local fd = assert(io.open(corrupt_blob, "r+b")); fd:seek("set", math.min(32, #orig - 1)); fd:write("X"); fd:close()
  local rc7, out7, err7 = run_host(corrupt_env)
  local repaired = read(corrupt_blob) == orig
  local st7 = cache_stats(corrupt_cache)
  reports["cache-corrupt"] = { rc = rc7, matches_puc = (rc7 == 0 and out7 == ref_out),
    sanitizer = looks_sanitized(err7), stderr_tail = err7:sub(-400),
    stdout_bytes = #out7, cache = st7, repaired = repaired,
    initial_rc = initial_rc, initial_matches_puc = (initial_out == ref_out) }
  report_pass("cache.corrupt-rejected-rebuilt", rc7, out7, err7, st7,
    initial_rc == 0 and initial_out == ref_out and repaired,
    string.format("initial_rc=%d restored=%s files=%d", initial_rc, tostring(repaired), st7.files))
else
  check("cache.corrupt-rejected-rebuilt", false,
    string.format("no cached .so found before corruption (initial_rc=%d initial_match=%s)",
      initial_rc, tostring(initial_out == ref_out)))
end

-- 8. Lifecycle under GC stress (250 stress + 25 normal uniques, bounded).
local stress_src = work .. "/stress_host.lua"
write(stress_src, [==[
local loadd = load
local keep = {}
for i = 1, 260 do
  local f = assert(loadd("return function(x) return x * 3 + " .. (i % 7) .. " end"))()
  assert(f(i) == i * 3 + (i % 7))
  if i % 50 == 0 then
    keep[#keep + 1] = f
    collectgarbage("collect")
  end
end
for _, f in ipairs(keep) do assert(type(f(1)) == "number") end
print("stress", #keep)
]==])
local stress_exe, serr = lab.compile(stress_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout })
if check("lifecycle.compile", stress_exe ~= nil and stress_exe ~= "", tostring(serr or ""):gsub("%s+", " "):sub(1, 200)) then
  local sref_rc, sref_out = lab.reference_run(stress_src, { timeout = 60 })
  local senv, sbase, scache, sxdg = env_for("lifecycle", "LUANC_DYNCACHE_BUDGET=0")
  local src, sout, serr2 = lab.exec("env LUANC_GCSTRESS=50 " .. senv .. " timeout -k 5 " .. opts.timeout .. " " .. q(stress_exe),
    { timeout = opts.timeout + 30 })
  local sst = cache_stats(scache)
  check("lifecycle.gcstress-memory-only-matches-puc",
    src == 0 and sout == sref_out and sst.files == 0 and not looks_sanitized(serr2),
    string.format("rc=%d match=%s files=%d sanitizer=%s err=%q", src, tostring(sout == sref_out),
      sst.files, tostring(looks_sanitized(serr2)), (serr2 or ""):gsub("%s+", " "):sub(1, 160)))
end

note("sanitizer.scope", "under ASan/UBSan this probe records close-path behavior (SEC-008) and direct-JIT call behavior (SEC-007) separately from unsanitized semantics")

local pass, fail, notes = 0, 0, 0
for _, c in ipairs(checks) do
  if c.note then notes = notes + 1 elseif c.ok then pass = pass + 1 else fail = fail + 1 end
end
write(opts.json, json.encode({
  pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  ref = { rc = ref_rc, bytes = #ref_out },
  cases = reports,
  summary = { total = #checks, pass = pass, fail = fail, notes = notes },
  checks = checks,
}) .. "\n")
local md = { "# Q13 independent Native Dynamic runtime matrix", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Result: **%d checks, %d pass, %d fail, %d notes**", #checks, pass, fail, notes), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |",
    c.note and "INFO" or (c.ok and "PASS" or "FAIL"), c.id,
    tostring(c.detail):gsub("\n", " "):gsub("|", "\\|"):sub(1, 280))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail, %d notes", #checks, pass, fail, notes))
os.exit(fail == 0 and 0 or 1)
