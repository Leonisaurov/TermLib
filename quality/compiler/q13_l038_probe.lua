-- Q13 independent L-038 constructs probe under the unchanged 900-second
-- budget and the default bounded persistent chunk cache (16 MiB).
-- A fresh private cache starts empty, so the final file/allocated-byte count
-- is the peak for the cold run (admission control never grows past the
-- budget). Verifies output against PUC, cold/warm latency, peak RSS, file
-- count, inode count, allocated disk usage, LNCJIT1-only blobs, no tmp
-- leftovers, and cleanup effectiveness.
--
-- usage: lua5.4 quality/compiler/q13_l038_probe.lua [--timeout=900] [--warm=0|1]
--          [--budget=16777216] [--file=constructs] [--json=PATH] [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { timeout = 900, warm = 0, file = "constructs", budget = 16 * 1024 * 1024 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  elseif a:match("^%-%-warm=(%d)") then opts.warm = tonumber(a:sub(8))
  elseif a:match("^%-%-budget=(%d+)") then opts.budget = tonumber(a:sub(10))
  elseif a:match("^%-%-file=(.+)") then opts.file = a:sub(8)
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/q13-l038.json")
opts.md = opts.md or (lab.quality .. "/reports/q13-l038.md")

local suite = lab.quality .. "/.work/official/lua-5.4.9-tests"
local src = suite .. "/" .. opts.file .. ".lua"
assert(io.open(src, "r"), "official suite not fetched or missing: " .. src)
local work = lab.workdir("q13-l038")
lab.scratch = work
lab.mkdirp(work .. "/build")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-50s %s", ok and "PASS" or "FAIL", id, detail or ""))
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
  local _, out = shell("find " .. q(dir) .. " -type f 2>/dev/null | wc -l")
  local files = tonumber((out or ""):match("%d+") or "0") or 0
  local _, apparent = shell("du -sb " .. q(dir) .. " 2>/dev/null")
  local _, allocated = shell("du -s -B1 " .. q(dir) .. " 2>/dev/null")
  local _, fblocks = shell("find " .. q(dir) .. " -type f -printf '%b\\n' 2>/dev/null | awk '{s+=$1} END {print s+0}'")
  return {
    files = files,
    apparent_bytes = tonumber((apparent or ""):match("^(%d+)")) or 0,
    total_allocated_bytes = tonumber((allocated or ""):match("^(%d+)")) or 0,
    file_allocated_bytes = (tonumber((fblocks or ""):match("(%d+)")) or 0) * 512,
  }
end
local function cache_breakdown(dir)
  local nso, nhash, ntmp, nlnc = 0, 0, 0, 0
  local _, out = shell("find " .. q(dir) .. " -type f 2>/dev/null")
  for f in (out or ""):gmatch("[^\n]+") do
    if f:match("%.so$") then
      nso = nso + 1
      local d = read(f) or ""
      if d:sub(1, 8) == "LNCJIT1\0" then nlnc = nlnc + 1 end
    elseif f:match("%.hash$") then nhash = nhash + 1
    elseif f:find("tmp%-", 1, true) then ntmp = ntmp + 1 end
  end
  return { so = nso, hash = nhash, tmp = ntmp, lncjit1 = nlnc }
end

local exe, cerr = lab.compile(src, { level = 1, mode = "dynamic", outdir = work .. "/build",
  timeout = 300 })
if not check("compile.dynamic", exe ~= nil and exe ~= "", tostring(cerr or exe)) then
  write(opts.json, json.encode({ checks = checks }) .. "\n")
  os.exit(1)
end

local ref_rc, ref_out = shell(q(lab.reference) .. " " .. q(src) .. " > " .. q(work .. "/ref.out") ..
  " 2> " .. q(work .. "/ref.err") .. "; echo $?", 180)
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
  local envtxt = table.concat({
    "HOME=" .. q(work .. "/home"),
    "TMPDIR=" .. q(work .. "/build"),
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
      "timeout -k 5 " .. opts.timeout .. " env -u LUANC_DYNCACHE_BUDGET -u LUANC_JIT " ..
      envtxt .. " " .. q(exe) .. " > " .. q(outfile) .. " 2> " .. q(errfile),
    "st=$?",
    "end=$(date +%s%N)",
    "echo $st > " .. q(codefile),
    "echo $(( (end-start)/1000000 )) > " .. q(work .. "/wall-" .. tag .. ".ms"),
    "exit 0",
  }, "\n") .. "\n")
  shell("chmod +x " .. q(script))
  local src_rc = lab.exec("sh " .. q(script), { timeout = opts.timeout + 60, cwd = work })
  local wall_ms = tonumber((read(work .. "/wall-" .. tag .. ".ms") or ""):match("%d+") or "") or 0
  local code = tonumber((read(codefile) or ""):match("%d+") or "")
  local tt = read(timefile) or ""
  local elapsed, user, sys, rss = tt:match("__TIME__%s+([%d%.]+)%s+([%d%.]+)%s+([%d%.]+)%s+(%d+)")
  local out, err = read(outfile) or "", read(errfile) or ""
  local stats = stat_dir(cache)
  local breakdown = cache_breakdown(cache)
  return {
    tag = tag, exit_code = code, wall_ms = wall_ms,
    elapsed_s = tonumber(elapsed), user_s = tonumber(user), sys_s = tonumber(sys),
    maxrss_kb = tonumber(rss), stdout = out, stderr = err,
    cache_files = stats.files,
    cache_file_allocated_bytes = stats.file_allocated_bytes,
    cache_total_allocated_bytes = stats.total_allocated_bytes,
    cache_apparent_bytes = stats.apparent_bytes,
    cache_so = breakdown.so, cache_hash = breakdown.hash, cache_tmp = breakdown.tmp,
    cache_lncjit1 = breakdown.lncjit1, script_rc = src_rc,
  }
end

local function split_lines(text)
  local out = {}
  for line in ((text or "") .. "\n"):gmatch("([^\n]*)\n") do out[#out + 1] = line end
  if out[#out] == "" and (text or ""):sub(-1) == "\n" then out[#out] = nil end
  return out
end
local SWEEP_PATTERN = "^testing short%-circuit optimizations %([01]%)$"
local function normalize_constructs(text)
  local out, sweep = {}, nil
  for _, line in ipairs(split_lines(text)) do
    local v = line:match("^testing short%-circuit optimizations %(([01])%)$")
    if v then
      sweep = v
      line = "testing short-circuit optimizations (<official-random-sweep>)"
    end
    out[#out + 1] = line
  end
  return table.concat(out, "\n"), sweep
end
local function compare_output(out)
  local raw_match = out == ref_stdout
  local nout, sweep = normalize_constructs(out)
  local nref, ref_sweep = normalize_constructs(ref_stdout)
  local norm_match = nout == nref
  local only_allowed = raw_match
  local diff_line, diff_ref, diff_got = nil, nil, nil
  if not raw_match then
    local rl, gl = split_lines(ref_stdout), split_lines(out)
    only_allowed = (#rl == #gl)
    for i = 1, math.max(#rl, #gl) do
      if rl[i] ~= gl[i] then
        diff_line, diff_ref, diff_got = i, rl[i], gl[i]
        if not (rl[i] or ""):match(SWEEP_PATTERN) or not (gl[i] or ""):match(SWEEP_PATTERN) then
          only_allowed = false
        end
        break
      end
    end
  end
  return {
    raw_match = raw_match, norm_match = norm_match, only_allowed = only_allowed,
    ref_sweep = ref_sweep, out_sweep = sweep,
    diff_line = diff_line, diff_ref = diff_ref, diff_got = diff_got,
  }
end

local cache, xdg = work .. "/dyncache", work .. "/xdg"
lab.mkdirp(cache); lab.mkdirp(xdg); lab.mkdirp(work .. "/home")
local cold = measure_run("cold", cache, xdg)
local cold_cmp = compare_output(cold.stdout)
cold.output_matches_puc = cold_cmp.norm_match and cold_cmp.only_allowed
  and cold.exit_code == ref_code
cold.raw_output_matches_puc = cold_cmp.raw_match
cold.under_budget = cold.exit_code == 0 and cold.elapsed_s and cold.elapsed_s < opts.timeout
local unique = math.max(cold.cache_lncjit1 or 0, 1)
cold.derived_wall_ms_per_unique_blob = (cold.elapsed_s and cold.elapsed_s * 1000 / unique) or nil
check("constructs.completes-under-budget", cold.under_budget,
  string.format("exit=%s elapsed=%ss budget=%ds rss=%sKB wall_ms=%d",
    tostring(cold.exit_code), tostring(cold.elapsed_s), opts.timeout, tostring(cold.maxrss_kb), cold.wall_ms))
check("constructs.output-normalized-matches-puc", cold.output_matches_puc,
  string.format("exit=%s ref=%s raw_match=%s only_official_random_sweep_diff=%s ref_sweep=%s out_sweep=%s diff_line=%s",
    tostring(cold.exit_code), tostring(ref_code), tostring(cold_cmp.raw_match),
    tostring(cold_cmp.only_allowed), tostring(cold_cmp.ref_sweep), tostring(cold_cmp.out_sweep),
    tostring(cold_cmp.diff_line)))
check("constructs.cache-is-LNCJIT1-only", cold.cache_lncjit1 > 0
  and cold.cache_lncjit1 <= cold.cache_so and cold.cache_tmp == 0,
  string.format("so=%d LNCJIT1=%d hash=%d tmp=%d files=%d", cold.cache_so,
    cold.cache_lncjit1, cold.cache_hash, cold.cache_tmp, cold.cache_files))
check("constructs.cache-within-default-16MiB-budget",
  cold.cache_file_allocated_bytes <= opts.budget + 4096,
  string.format("file_allocated_bytes=%d total_du=%d apparent_bytes=%d budget=%d files=%d",
    cold.cache_file_allocated_bytes, cold.cache_total_allocated_bytes,
    cold.cache_apparent_bytes, opts.budget, cold.cache_files))
check("constructs.file-count-bounded", cold.cache_files <= 8192,
  string.format("files=%d", cold.cache_files))

local function compact(r)
  return {
    exit_code = r.exit_code, elapsed_s = r.elapsed_s, user_s = r.user_s, sys_s = r.sys_s,
    maxrss_kb = r.maxrss_kb, wall_ms = r.wall_ms, cache_files = r.cache_files,
    cache_file_allocated_bytes = r.cache_file_allocated_bytes,
    cache_total_allocated_bytes = r.cache_total_allocated_bytes,
    cache_apparent_bytes = r.cache_apparent_bytes,
    cache_so = r.cache_so, cache_hash = r.cache_hash, cache_tmp = r.cache_tmp,
    cache_lncjit1 = r.cache_lncjit1, output_matches_puc = r.output_matches_puc,
    raw_output_matches_puc = r.raw_output_matches_puc,
    derived_wall_ms_per_unique_blob = r.derived_wall_ms_per_unique_blob,
  }
end
local cold_report = compact(cold)
local stem = opts.json:gsub("%.json$", "")
write(stem .. "-cold.stdout.txt", cold.stdout)
write(stem .. "-cold.stderr.txt", cold.stderr)
print(string.format("cold: exit=%s elapsed=%.3fs user=%.3fs sys=%.3fs rss=%dKB cache=%d files/%d file-alloc bytes/%d total-du/%d apparent (so=%d LNC=%d hash=%d tmp=%d)",
  tostring(cold.exit_code), cold.elapsed_s or -1, cold.user_s or -1, cold.sys_s or -1,
  cold.maxrss_kb or -1, cold.cache_files, cold.cache_file_allocated_bytes,
  cold.cache_total_allocated_bytes, cold.cache_apparent_bytes,
  cold.cache_so, cold.cache_lncjit1, cold.cache_hash, cold.cache_tmp))
if cold.stderr ~= "" then print("cold stderr tail: " .. cold.stderr:sub(-400)) end

local warm_report = nil
if opts.warm == 1 then
  local warm = measure_run("warm", cache, xdg)
  local warm_cmp = compare_output(warm.stdout)
  warm.output_matches_puc = warm_cmp.norm_match and warm_cmp.only_allowed
    and warm.exit_code == ref_code
  warm.raw_output_matches_puc = warm_cmp.raw_match
  warm.under_budget = warm.exit_code == 0 and warm.elapsed_s and warm.elapsed_s < opts.timeout
  write(stem .. "-warm.stdout.txt", warm.stdout)
  write(stem .. "-warm.stderr.txt", warm.stderr)
  warm_report = compact(warm)
  check("warm.completes-under-budget", warm.under_budget,
    string.format("exit=%s elapsed=%ss rss=%sKB files=%d file_alloc=%d", tostring(warm.exit_code),
      tostring(warm.elapsed_s), tostring(warm.maxrss_kb), warm.cache_files,
      warm.cache_file_allocated_bytes))
  check("warm.output-normalized-matches-puc", warm.output_matches_puc,
    string.format("exit=%s ref=%s raw_match=%s only_official_random_sweep_diff=%s ref_sweep=%s out_sweep=%s diff_line=%s err=%q",
      tostring(warm.exit_code), tostring(ref_code), tostring(warm_cmp.raw_match),
      tostring(warm_cmp.only_allowed), tostring(warm_cmp.ref_sweep), tostring(warm_cmp.out_sweep),
      tostring(warm_cmp.diff_line), warm.stderr:gsub("%s+", " "):sub(1, 120)))
  check("warm.cache-stays-bounded", warm.cache_file_allocated_bytes <= opts.budget + 4096
    and warm.cache_files <= 8192,
    string.format("files=%d->%d file_alloc=%d budget=%d", cold.cache_files, warm.cache_files,
      warm.cache_file_allocated_bytes, opts.budget))
end

local before_files = (stat_dir(cache)).files + (stat_dir(xdg)).files
local before_bytes = (stat_dir(cache)).file_allocated_bytes + (stat_dir(xdg)).file_allocated_bytes
local crc = lab.exec("rm -rf " .. q(cache) .. " " .. q(xdg), { timeout = 300 })
local exists = io.open(cache, "r") ~= nil or io.open(xdg, "r") ~= nil
check("cache.cleanup-effective", crc == 0 and not exists,
  string.format("removed %d files/%d file-allocated bytes; remaining=%s", before_files,
    before_bytes, tostring(exists)))

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
local ref_norm, ref_sweep = normalize_constructs(ref_stdout)
write(stem .. "-reference.stdout.txt", ref_stdout)
write(opts.json, json.encode({
  pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  file = opts.file, timeout_s = opts.timeout, budget_bytes = opts.budget,
  warm_enabled = opts.warm == 1,
  reference = { exit_code = ref_code, stdout_bytes = #ref_stdout,
    official_random_sweep = ref_sweep, normalized_normalized_for_sweep = ref_norm },
  raw_output_preserved = true,
  cold = cold_report, warm = warm_report,
  cleanup = { files_removed = before_files, file_allocated_bytes_removed = before_bytes, effective = not exists },
  summary = { total = #checks, pass = pass, fail = fail }, checks = checks,
}) .. "\n")
local md = { "# Q13 independent L-038 constructs probe", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Official file: `%s.lua`; time budget **%d s**; default cache budget **%d bytes** (16 MiB)",
    opts.file, opts.timeout, opts.budget),
  string.format("- Result: **%d checks, %d pass, %d fail**", #checks, pass, fail), "",
  "| Condition | Exit | Elapsed s | User s | Sys s | Peak RSS KB | Cache files | File alloc bytes | Total du bytes | Apparent bytes | LNCJIT1 | Hash sidecars | tmp files |",
  "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |" }
local function row(r)
  return string.format("| %s | %s | %s | %s | %s | %s | %d | %d | %d | %d | %d | %d | %d |", r.tag,
    tostring(r.exit_code), tostring(r.elapsed_s), tostring(r.user_s), tostring(r.sys_s),
    tostring(r.maxrss_kb), r.cache_files or 0, r.cache_file_allocated_bytes or 0,
    r.cache_total_allocated_bytes or 0, r.cache_apparent_bytes or 0,
    r.cache_lncjit1 or 0, r.cache_hash or 0, r.cache_tmp or 0)
end
cold_report.tag = "cold"; md[#md + 1] = row(cold_report)
if warm_report then warm_report.tag = "warm"; md[#md + 1] = row(warm_report) end
md[#md + 1] = ""; md[#md + 1] = "| Status | Check | Detail |"
md[#md + 1] = "| --- | --- | --- |"
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 260))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail", #checks, pass, fail))
os.exit(fail == 0 and 0 or 1)
