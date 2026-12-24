-- Independent L-038 probe: official constructs.lua in Native Dynamic with
-- the original 900-second budget (never increased), measuring elapsed time,
-- peak RSS, cache storage/file count, mean wall cost per unique native blob,
-- cold vs warm cache (optional second run), and verifying cache cleanup.
--
-- usage: lua5.4 quality/compiler/l038_probe.lua [--timeout=900] [--warm=0|1]
--          [--file=constructs] [--json=PATH] [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { timeout = 900, warm = 0, file = "constructs" }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  elseif a:match("^%-%-warm=(%d)") then opts.warm = tonumber(a:sub(8))
  elseif a:match("^%-%-file=(.+)") then opts.file = a:sub(8)
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/l038-probe.json")
opts.md = opts.md or (lab.quality .. "/reports/l038-probe.md")

local suite = lab.quality .. "/.work/official/lua-5.4.9-tests"
local src = suite .. "/" .. opts.file .. ".lua"
assert(io.open(src, "r"), "official suite not fetched or missing: " .. src)
local work = lab.workdir("l038")
lab.scratch = work
lab.mkdirp(work .. "/build")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-44s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function q(s) return lab.shquote(s) end
local function shell(cmd, timeout)
  local rc, out, err = lab.exec(cmd, { timeout = timeout or 60, cwd = work })
  return rc, out or "", err or ""
end
local function stat_dir(dir)
  local rc, out = shell("find " .. q(dir) .. " -type f 2>/dev/null | wc -l")
  local files = tonumber((out or ""):match("%d+") or "0")
  local rc2, out2 = shell("du -sb " .. q(dir) .. " 2>/dev/null")
  local bytes = tonumber((out2 or ""):match("^(%d+)"))
  return { files = files, bytes = bytes or 0 }
end
local function cache_breakdown(dir)
  local nso, nhash, ntmp, nlnc = 0, 0, 0, 0
  local rc, out = shell("find " .. q(dir) .. " -type f 2>/dev/null")
  for f in (out or ""):gmatch("[^\n]+") do
    if f:match("%.so$") then
      nso = nso + 1
      local d = read(f) or ""
      if d:sub(1, 8) == "LNCJIT1\0" then nlnc = nlnc + 1 end
    elseif f:match("%.hash$") then nhash = nhash + 1
    elseif f:match("tmp%-") then ntmp = ntmp + 1 end
  end
  return { so = nso, hash = nhash, tmp = ntmp, lncjit1 = nlnc }
end

-- Compile the official file itself in dynamic mode once.
local exe, cerr = lab.compile(src, { level = 1, mode = "dynamic", outdir = work .. "/build",
  timeout = 300 })
if not check("compile.dynamic", exe ~= nil and exe ~= "", tostring(cerr or exe)) then
  write(opts.json, json.encode({ checks = checks }) .. "\n")
  os.exit(1)
end

-- PUC reference output/exit for the same official file.
local ref_rc, ref_out, ref_err = shell(q(lab.reference) .. " " .. q(src) .. " > " .. q(work .. "/ref.out") .. " 2> " .. q(work .. "/ref.err") .. "; echo $?", 180)
if not io.open(work .. "/ref.out") then end
local ref_code = tonumber((ref_out or ""):match("(%d+)%s*$") or "")
local ref_stdout = read(work .. "/ref.out") or ""
check("puc-reference.passes", ref_code == 0 and #ref_stdout > 0,
  string.format("rc=%s out_bytes=%d", tostring(ref_code), #ref_stdout))

local function measure_run(tag, cache, xdg)
  local timefile = work .. "/time-" .. tag .. ".txt"
  local outfile = work .. "/out-" .. tag .. ".txt"
  local errfile = work .. "/err-" .. tag .. ".txt"
  local codefile = work .. "/code-" .. tag .. ".txt"
  local script = work .. "/run-" .. tag .. ".sh"
  local env = table.concat({
    "TMPDIR=" .. q(work .. "/build"),
    "HOME=" .. q(work .. "/home"),
    "XDG_CACHE_HOME=" .. q(xdg),
    "LUANC_DYNCACHE=" .. q(cache),
    "LUANC_RUNTIME_DIR=" .. q(lab.luanc .. "/compiler/src/luanc/backend/c/runtime"),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(lab.luanc .. "/compiler/tools/luanc.lua")),
  }, " ")
  write(script, table.concat({
    "#!/bin/sh",
    "cd " .. q(suite),
    "start=$(date +%s%N)",
    "/usr/bin/time -o " .. q(timefile) .. " -f '__TIME__ %e %U %S %M' " ..
      "timeout -k 5 " .. opts.timeout .. " env " .. env .. " " .. q(exe) ..
      " > " .. q(outfile) .. " 2> " .. q(errfile),
    "st=$?",
    "end=$(date +%s%N)",
    "echo $st > " .. q(codefile),
    "echo $(( (end-start)/1000000 )) > " .. q(work .. "/wall-" .. tag .. ".ms"),
    "exit 0",
  }, "\n") .. "\n")
  shell("chmod +x " .. q(script))
  local t0 = os.time()
  local src_rc = lab.exec("sh " .. q(script), { timeout = opts.timeout + 60, cwd = work })
  local wall_ms = tonumber((read(work .. "/wall-" .. tag .. ".ms") or ""):match("%d+") or "") or 0
  local code = tonumber((read(codefile) or ""):match("%d+") or "")
  local time_text = read(timefile) or ""
  local elapsed, user, sys, rss = time_text:match("__TIME__%s+([%d%.]+)%s+([%d%.]+)%s+([%d%.]+)%s+(%d+)")
  local out = read(outfile) or ""
  local err = read(errfile) or ""
  local stats = stat_dir(cache)
  local breakdown = cache_breakdown(cache)
  return {
    tag = tag,
    exit_code = code,
    wall_ms = wall_ms,
    elapsed_s = tonumber(elapsed),
    user_s = tonumber(user),
    sys_s = tonumber(sys),
    maxrss_kb = tonumber(rss),
    stdout = out,
    stderr = err,
    cache_files = stats.files,
    cache_bytes = stats.bytes,
    cache_so = breakdown.so,
    cache_hash = breakdown.hash,
    cache_tmp = breakdown.tmp,
    cache_lncjit1 = breakdown.lncjit1,
    script_rc = src_rc,
  }
end

local cov_rc, cov_out = 0, ""
local cache = work .. "/dyncache"
local xdg = work .. "/xdg"
lab.mkdirp(cache); lab.mkdirp(xdg); lab.mkdirp(work .. "/home")
local cold = measure_run("cold", cache, xdg)
cold.output_matches_puc = cold.stdout == ref_stdout and cold.exit_code == ref_code
cold.under_budget = cold.exit_code == 0 and cold.elapsed_s and cold.elapsed_s < opts.timeout
local unique = math.max(cold.cache_lncjit1 or 0, 1)
cold.derived_wall_ms_per_unique_blob = (cold.elapsed_s and cold.elapsed_s * 1000 / unique) or nil

check("constructs.completes-under-budget", cold.under_budget,
  string.format("exit=%s elapsed=%ss budget=%ds maxrss=%sKB wall_ms=%d",
    tostring(cold.exit_code), tostring(cold.elapsed_s), opts.timeout, tostring(cold.maxrss_kb), cold.wall_ms))
check("constructs.output-matches-puc", cold.output_matches_puc,
  string.format("exit=%s ref=%s out=%q ref_out=%q err_tail=%q", tostring(cold.exit_code),
    tostring(ref_code), cold.stdout:sub(-80), ref_stdout:sub(-80), cold.stderr:sub(-160)))
check("constructs.cache-is-LNCJIT1", cold.cache_lncjit1 > 0
  and cold.cache_lncjit1 <= cold.cache_so and cold.cache_tmp == 0,
  string.format("so=%d LNCJIT1=%d hash=%d tmp=%d files=%d bytes=%d",
    cold.cache_so, cold.cache_lncjit1, cold.cache_hash, cold.cache_tmp,
    cold.cache_files, cold.cache_bytes))
local cold_report = {
  exit_code = cold.exit_code, elapsed_s = cold.elapsed_s, user_s = cold.user_s,
  sys_s = cold.sys_s, maxrss_kb = cold.maxrss_kb, wall_ms = cold.wall_ms,
  cache_files = cold.cache_files, cache_bytes = cold.cache_bytes,
  cache_so = cold.cache_so, cache_hash = cold.cache_hash, cache_tmp = cold.cache_tmp,
  cache_lncjit1 = cold.cache_lncjit1,
  derived_wall_ms_per_unique_blob = cold.derived_wall_ms_per_unique_blob,
  output_matches_puc = cold.output_matches_puc,
}
print(string.format("cold: exit=%s elapsed=%.3fs user=%.3fs sys=%.3fs maxrss=%dKB cache=%d files/%d bytes (so=%d lnc=%d hash=%d tmp=%d) derived=%.4fms/blob",
  tostring(cold.exit_code), cold.elapsed_s or -1, cold.user_s or -1, cold.sys_s or -1,
  cold.maxrss_kb or -1, cold.cache_files, cold.cache_bytes, cold.cache_so,
  cold.cache_lncjit1, cold.cache_hash, cold.cache_tmp,
  cold.derived_wall_ms_per_unique_blob or -1))
if cold.stderr ~= "" then print("cold stderr tail: " .. cold.stderr:sub(-400)) end

local warm_report = nil
if opts.warm == 1 then
  local warm = measure_run("warm", cache, xdg)
  warm.output_matches_puc = warm.stdout == ref_stdout and warm.exit_code == ref_code
  warm.under_budget = warm.exit_code == 0 and warm.elapsed_s and warm.elapsed_s < opts.timeout
  warm_report = {
    exit_code = warm.exit_code, elapsed_s = warm.elapsed_s, user_s = warm.user_s,
    sys_s = warm.sys_s, maxrss_kb = warm.maxrss_kb, wall_ms = warm.wall_ms,
    cache_files = warm.cache_files, cache_bytes = warm.cache_bytes,
    cache_so = warm.cache_so, cache_hash = warm.cache_hash, cache_tmp = warm.cache_tmp,
    cache_lncjit1 = warm.cache_lncjit1,
    output_matches_puc = warm.output_matches_puc,
  }
  check("warm.completes-under-budget", warm.under_budget,
    string.format("exit=%s elapsed=%ss maxrss=%sKB files=%d bytes=%d",
      tostring(warm.exit_code), tostring(warm.elapsed_s), tostring(warm.maxrss_kb),
      warm.cache_files, warm.cache_bytes))
  check("warm.output-matches-puc", warm.output_matches_puc,
    string.format("exit=%s ref=%s", tostring(warm.exit_code), tostring(ref_code)))
  print(string.format("warm: exit=%s elapsed=%.3fs maxrss=%dKB cache=%d files/%d bytes",
    tostring(warm.exit_code), warm.elapsed_s or -1, warm.maxrss_kb or -1,
    warm.cache_files, warm.cache_bytes))
end

-- Cleanup effectiveness: remove both cache directories and verify absence.
local before_cleanup_files = (stat_dir(cache)).files + (stat_dir(xdg)).files
local before_cleanup_bytes = (stat_dir(cache)).bytes + (stat_dir(xdg)).bytes
local crc = lab.exec("rm -rf " .. q(cache) .. " " .. q(xdg), { timeout = 300 })
local exists = io.open(cache, "r") ~= nil or io.open(xdg, "r") ~= nil
check("cache.cleanup-effective", crc == 0 and not exists,
  string.format("removed %d files/%d bytes; remaining=%s", before_cleanup_files,
    before_cleanup_bytes, tostring(exists)))

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
write(opts.json, json.encode({
  pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  file = opts.file, timeout_s = opts.timeout, warm_enabled = opts.warm == 1,
  reference = { exit_code = ref_code, stdout_bytes = #ref_stdout },
  cold = cold_report, warm = warm_report,
  cleanup = { files_removed = before_cleanup_files, bytes_removed = before_cleanup_bytes, effective = not exists },
  summary = { total = #checks, pass = pass, fail = fail }, checks = checks,
}) .. "\n")
local md = { "# Independent L-038 constructs probe", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Official file: `%s.lua`; budget: **%d s** (not increased)", opts.file, opts.timeout),
  string.format("- Result: **%d checks, %d pass, %d fail**", #checks, pass, fail), "",
  "| Condition | Exit | Elapsed s | User s | Sys s | Peak RSS KB | Cache files | Cache bytes | LNCJIT1 blobs | Derived ms/blob |",
  "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |" }
local function metric(r)
  if not r then return nil end
  return string.format("| %s | %s | %s | %s | %s | %s | %d | %d | %d | %s |", r.tag or "-",
    tostring(r.exit_code), tostring(r.elapsed_s), tostring(r.user_s), tostring(r.sys_s),
    tostring(r.maxrss_kb), r.cache_files or 0, r.cache_bytes or 0,
    r.cache_lncjit1 or 0, r.derived_wall_ms_per_unique_blob and
      string.format("%.4f", r.derived_wall_ms_per_unique_blob) or "-")
end
local cold_row = metric(cold); md[#md + 1] = cold_row
if warm_report then
  warm_report.tag = "warm"
  md[#md + 1] = metric(warm_report)
end
md[#md + 1] = ""
md[#md + 1] = "| Status | Check | Detail |"
md[#md + 1] = "| --- | --- | --- |"
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 240))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
-- Keep the report even on failure; runtime workdir is removed unless kept.
os.exit(fail == 0 and 0 or 1)
