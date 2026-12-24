-- Adapt the official Lua 5.4 test suite to the differential oracle.
--
-- For every selected file:
--   1. run it with PUC Lua 5.4 in the suite directory (never edited);
--      a file that does not pass there is SKIP, not a LuaNC result;
--   2. compile it with the real LuaNC CLI and run the native executable;
--   3. PASS only when the native run exits 0 with the oracle's stdout.
--
-- usage: lua5.4 quality/oracle/run_official.lua [--all] [--files=a,b,c]
--          [--json=PATH] [--md=PATH] [--level=N] [--mode=strict|dynamic] [--keep]
--          [--baseline=PATH] [--update-baseline] [--shard=N/M] [--timeout=SECONDS]
-- Requires quality/oracle/fetch_official.sh to have run first.
--
-- Baseline: one "file<TAB>status" per known result (an optional signature
-- third field, and an optional "mode:" prefix on the file for a result that
-- only happens in that mode, e.g. "dynamic:bitwise"). A failure listed there
-- is KNOWN, a listed file that now passes is XPASS (reported, never silently
-- dropped), and anything else that is not PASS is NEW and fails the run.
-- SKIP (the oracle itself cannot run the file here) is never a product result.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local DEFAULT_FILES = {
  "attrib", "bitwise", "bwcoercion", "calls", "closure", "constructs",
  "coroutine", "errors", "events", "files", "gc", "goto", "literals",
  "locals", "math", "nextvar", "pm", "sort", "strings", "utf8", "vararg",
}
-- Deliberately not in the default set:
--   api, code, main, db, tpack, big, heavy, cstack, gengc, tracegc
-- (C API/internal builds, the C debug library, string.pack, multi-GB or
-- C-stack stress, or debug hooks - all documented gaps or host limits).

local opts = { level = 1, files = nil, keep = false, update_baseline = false, mode = "strict", timeout = 120 }
for _, a in ipairs(arg or {}) do
  if a == "--all" then opts.files = "ALL"
  elseif a:match("^%-%-files=") then opts.files = a:sub(9)
  elseif a:match("^%-%-mode=") then opts.mode = a:sub(8)
  elseif a:match("^%-%-level=(%d)") then opts.level = tonumber(a:sub(9))
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  elseif a == "--keep" then opts.keep = true
  elseif a == "--update-baseline" then opts.update_baseline = true
  elseif a:match("^%-%-baseline=") then opts.baseline = a:sub(12)
  elseif a:match("^%-%-baseline%-from=") then opts.baseline_from = a:sub(17)
  elseif a:match("^%-%-shard=(%d+)/(%d+)") then
    opts.shard, opts.shards = tonumber(a:match("^%-%-shard=(%d+)/(%d+)")),
      tonumber(a:match("/(%d+)$"))
  elseif a:match("^%-%-exclude=") then
    opts.exclude = {}
    for name in a:sub(11):gmatch("[^,]+") do opts.exclude[name] = true end
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.baseline = opts.baseline or (lab.quality .. "/oracle/baseline.txt")
opts.json = opts.json or (lab.quality .. "/reports/official-latest.json")
opts.md = opts.md or (lab.quality .. "/reports/official-latest.md")

-- Short cause token of a result, so a baseline entry matches the same failure
-- and not merely the same coarse status (a C runtime that no longer compiles
-- must not hide behind a known "module not found" COMPILE_ERROR).
local function signature(r)
  local d = (r.detail or ""):lower()
  if d:find("luanc_lib%.c") and d:find("error:") then return "c-runtime" end
  local mod = d:match("module '([^']+)' not found")
  if mod then return "module:" .. mod end
  if d:find("too many registers") then return "registers" end
  if d:find("too many local") then return "locals" end
  if d:find("to%-be%-closed") then return "close" end
  if r.status == "CRASH" then return "crash" end
  if r.status == "TIMEOUT" then return "timeout" end
  if r.status == "FAIL" then
    local file, line = d:match("([%w_%-%.]+)%.lua:(%d+)")
    if file then return "fail:" .. file .. ":" .. line end
    return "fail:" .. d:gsub("%s+", " "):sub(1, 50)
  end
  return r.status
end

-- Regenerate the baseline from an earlier report with the SAME signature
-- function, without running anything: --baseline-from=REPORT.json
if opts.baseline_from then
  local data = lab.readfile(opts.baseline_from)
  if not data then error("cannot read " .. opts.baseline_from) end
  local report = json.decode(data)
  if not report then error("not JSON: " .. opts.baseline_from) end
  -- Merge: entries of files not present in this report are kept, so a
  -- standard-set report never erases the full-set baseline. A mode-prefixed
  -- entry ("dynamic:bitwise") only matches a result of that mode.
  local report_mode = report.mode or "strict"
  local function key_of(file)
    return report_mode == "strict" and file or (report_mode .. ":" .. file)
  end
  local entries = {}
  local seen = {}
  for line in (lab.readfile(opts.baseline) or ""):gmatch("[^\n]+") do
    if line:sub(1, 1) ~= "#" then
      local file, status, sig = line:match("^(.-)\t(.-)\t(.-)$")
      if not file then file, status = line:match("^(.-)\t(.-)$") end
      if file then entries[#entries + 1] = { file = file, status = status, sig = sig } end
    end
  end
  for _, e in ipairs(entries) do
    for _, r in ipairs(report.results or {}) do
      if key_of(r.file) == e.file and r.status ~= "PASS" and r.status ~= "SKIP" and r.status ~= "EXCLUDED" then
        e.status, e.sig = r.status, signature(r)
      end
    end
  end
  for _, r in ipairs(report.results or {}) do
    local listed = false
    for _, e in ipairs(entries) do if e.file == key_of(r.file) then listed = true end end
    if not listed and r.status ~= "PASS" and r.status ~= "SKIP" and r.status ~= "EXCLUDED" then
      entries[#entries + 1] = { file = key_of(r.file), status = r.status, sig = signature(r) }
    end
  end
  local lines = {}
  for _, e in ipairs(entries) do lines[#lines + 1] = e.file .. "\t" .. e.status .. "\t" .. (e.sig or "") end
  table.sort(lines)
  lab.writefile(opts.baseline, table.concat({
    "# Known results of the official Lua 5.4.9 suite at the pinned LuaNC revision.",
    "# Format: file<TAB>status<TAB>signature. Signature is a short cause token.",
    "# A listed result is KNOWN; a listed file that passes is XPASS; anything",
    "# else that is not PASS is NEW. Regenerate with --baseline-from=REPORT.json",
    "# after re-verifying, never to make a red run green.",
  }, "\n") .. "\n" .. table.concat(lines, "\n") .. "\n")
  print(string.format("baseline written: %s (%d entries)", opts.baseline, #lines))
  os.exit(0)
end

local suite = lab.quality .. "/.work/official/lua-5.4.9-tests"
local probe = io.open(suite .. "/all.lua", "r")
if not probe then
  error("official suite not fetched: run quality/oracle/fetch_official.sh")
end
probe:close()

local files
if opts.files == "ALL" then
  files = {}
  local p = io.popen("ls " .. lab.shquote(suite) .. "/*.lua 2>/dev/null")
  for line in p:lines() do
    local name = line:match("([^/]+)%.lua$")
    if name ~= "all" and name ~= "T" then files[#files + 1] = name end
  end
  p:close()
  table.sort(files)
elseif opts.files then
  files = {}
  for name in opts.files:gmatch("[^,]+") do files[#files + 1] = name:gsub("%.lua$", "") end
else
  files = DEFAULT_FILES
end
if opts.shard then
  local selected = {}
  for i, name in ipairs(files) do
    if (i - 1) % opts.shards == opts.shard - 1 then selected[#selected + 1] = name end
  end
  files = selected
end
-- Excluded files stay visible in the report as EXCLUDED, never silently gone.
local excluded = {}
if opts.exclude then
  local kept = {}
  for _, name in ipairs(files) do
    if opts.exclude[name] then excluded[#excluded + 1] = name else kept[#kept + 1] = name end
  end
  files = kept
end

local work = lab.workdir("official")
lab.scratch = work
lab.mkdirp(work .. "/build")

local results = {}
local function record(entry)
  results[#results + 1] = entry
  print(string.format("%-14s %-18s %s", entry.status, entry.file, entry.detail or ""))
end

for _, name in ipairs(files) do
  local path = suite .. "/" .. name .. ".lua"
  if not io.open(path, "r") then
    record({ file = name, status = "MISSING", detail = "no such file in the suite" })
  else
    local ref_rc, ref_out, ref_err = lab.reference_run(path, { cwd = suite, timeout = 120 })
    if ref_rc ~= 0 then
      record({ file = name, status = "SKIP",
        detail = "reference " .. lab.exit_label(ref_rc) .. ": " .. ref_err:gsub("%s+$", ""):sub(1, 160) })
    else
      local exe, err = lab.compile(path, { level = opts.level, outdir = work .. "/build", mode = opts.mode, timeout = opts.timeout })
      if not exe then
        record({ file = name, status = "COMPILE_ERROR", detail = err:gsub("%s+", " "):sub(1, 2000) })
      else
        local rc, out, stderr = lab.run_exe(exe, { cwd = suite, timeout = opts.timeout })
        if rc == 124 then
          record({ file = name, status = "TIMEOUT", detail = "native run exceeded " .. opts.timeout .. "s" })
        elseif rc >= 128 then
          record({ file = name, status = "CRASH",
            detail = lab.exit_label(rc) ..
              ((stderr or ""):match("%S") and (": " .. stderr:gsub("%s+", " "):sub(1, 240)) or "") })
        elseif rc ~= 0 then
          record({ file = name, status = "FAIL",
            detail = "exit " .. rc .. ": " .. stderr:gsub("%s+$", ""):sub(1, 240) })
        elseif out ~= ref_out then
          if normalize_implementation_dependent_stdout(out)
             == normalize_implementation_dependent_stdout(ref_out) then
            record({ file = name, status = "PASS",
              detail = "normalized implementation-dependent stack-depth line (raw stdout differs)" })
          else
            local line, r, g = lab.first_diff(ref_out, out)
            record({ file = name, status = "PASS_STDOUT_DIFF",
              detail = string.format("line %d ref=%q got=%q", line or 0, r or "", g or "") })
          end
        else
          record({ file = name, status = "PASS" })
        end
      end
    end
  end
end

for _, name in ipairs(excluded) do
  record({ file = name, status = "EXCLUDED",
    detail = "resource-limit file; run on demand with --files=" .. name })
end

-- Category: what kind of gap a result exposes, for the per-revision matrix.
local function category(r)
  if r.status == "SKIP" then return "environment" end
  if r.status == "EXCLUDED" then return "excluded" end
  if r.status == "PASS" then return "pass" end
  local d = (r.detail or ""):lower()
  -- The strict-AOT contract refusing a run-time chunk: a contract boundary,
  -- not a runtime defect. The dynamic-mode report decides what lies beyond.
  if d:find("dynamic code loading is not available") then return "aot-contract" end
  if r.status == "COMPILE_ERROR" then
    if d:find("module '.-' not found") then return "stdlib-module" end
    if d:find("too many registers") or d:find("too many local") then return "compile-limit" end
    return "compile-semantics"
  end
  if r.status == "CRASH" or r.status == "TIMEOUT" then return "runtime" end
  if d:find("attempt to call a nil value") then return "stdlib-missing" end
  return "semantics"
end
for _, r in ipairs(results) do r.category = category(r) end

-- Baseline verdicts: KNOWN (listed with the same cause signature), NEW
-- (unlisted or changed), XPASS (listed and now passing), SKIP (oracle or
-- environment, never a product result).
local baseline = {}
for line in (lab.readfile(opts.baseline) or ""):gmatch("[^\n]+") do
  if line:sub(1, 1) ~= "#" then
    local f, s, g = line:match("^(.-)\t(.-)\t(.-)$")
    if not f then f, s = line:match("^(.-)\t(.-)$") end
    if f then baseline[f] = { status = s, sig = g } end
  end
end
-- A result is looked up by "mode:file" first, then by plain file.
local function baseline_of(mode, file)
  return baseline[mode .. ":" .. file] or baseline[file]
end
-- Oracle normalization (documented in quality/compiler/errors_oracle.lua and
-- the Q12 report): the official errors.lua prints the recursion count that
-- triggered a catchable stack overflow: "(expected stack overflow after N
-- calls)". Lua 5.4 does not specify a recursion/C-stack limit, so N is
-- implementation-dependent. The exact line is replaced symmetrically on the
-- reference and candidate sides before stdout comparison; every other line,
-- exit code and assertion still has to match. Official errors.lua also asserts
-- the stack-overflow error itself, so a missing/incorrect error still fails.
local function normalize_implementation_dependent_stdout(text)
  local out = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    if line:match("^%(expected stack overflow after %d+ calls%)$") then
      line = "(expected stack overflow after <implementation-dependent> calls)"
    end
    out[#out + 1] = line
  end
  return table.concat(out, "\n")
end
local summary = { total = #results, pass = 0, skip = 0, known = 0, new = 0, xpass = 0,
  by_status = {}, by_category = {} }
for _, r in ipairs(results) do
  summary.by_status[r.status] = (summary.by_status[r.status] or 0) + 1
  summary.by_category[r.category] = (summary.by_category[r.category] or 0) + 1
  if r.status == "PASS" then
    summary.pass = summary.pass + 1
    if baseline_of(opts.mode, r.file) then r.verdict = "XPASS"; summary.xpass = summary.xpass + 1
    else r.verdict = "PASS" end
  elseif r.status == "SKIP" or r.status == "EXCLUDED" then
    r.verdict = r.status
    if r.status == "SKIP" then summary.skip = summary.skip + 1
    else summary.excluded = (summary.excluded or 0) + 1 end
  else
    local b = baseline_of(opts.mode, r.file)
    local sig = signature(r)
    if b and b.status == r.status and (not b.sig or sig:find(b.sig, 1, true)) then
      r.verdict = "KNOWN"; summary.known = summary.known + 1
    else
      r.verdict = "NEW"; summary.new = summary.new + 1
    end
  end
end

if opts.update_baseline then
  for _, r in ipairs(results) do
    if r.status ~= "PASS" and r.status ~= "SKIP" then
      local key = opts.mode == "strict" and r.file or (opts.mode .. ":" .. r.file)
      baseline[key] = { status = r.status, sig = signature(r) }
    end
  end
  local entries = {}
  for f, b in pairs(baseline) do entries[#entries + 1] = f .. "\t" .. b.status .. "\t" .. (b.sig or "") end
  table.sort(entries)
  lab.writefile(opts.baseline, table.concat(entries, "\n") .. "\n")
  print("baseline written: " .. opts.baseline .. " (" .. #entries .. " entries)")
end

lab.writefile(opts.json, json.encode({
  pin = lab.pins(),
  suite = { version = "lua-5.4.9-tests", sha256 = "7d971845f545ffc09fbb3128a86b2c6524161c70d0fdf0154a16e8c00c343fca" },
  mode = opts.mode,
  level = opts.level, shard = opts.shard, shards = opts.shards,
  summary = summary, results = results,
}) .. "\n")

local counts = {}
for cat, n in pairs(summary.by_category) do counts[#counts + 1] = string.format("%s=%d", cat, n) end
table.sort(counts)
local md = { "# Official Lua 5.4.9 suite adapted to LuaNC", "",
  string.format("- Pins: product `%s`, LuaNC `%s`; oracle `lua5.4`; level -O%d; mode %s",
    lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7), opts.level, opts.mode),
  "- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)" ..
    (opts.shard and string.format("; shard %d/%d", opts.shard, opts.shards) or ""),
  string.format("- Result: **%d files, %d pass, %d skip, %d known, %d NEW, %d XPASS**",
    summary.total, summary.pass, summary.skip, summary.known, summary.new, summary.xpass),
  "- By category: " .. table.concat(counts, ", "), "",
  "| Verdict | Status | Category | File | Detail |", "| --- | --- | --- | --- | --- |" }
for _, r in ipairs(results) do
  md[#md + 1] = string.format("| %s | %s | %s | `%s` | %s |", r.verdict, r.status, r.category,
    r.file, (r.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 240))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")

print(string.format("\n%d files, %d pass, %d skip, %d known, %d NEW, %d XPASS",
  summary.total, summary.pass, summary.skip, summary.known, summary.new, summary.xpass))
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
os.exit(summary.new == 0 and 0 or 1)
