-- Differential corpus runner: PUC Lua 5.4 oracle vs LuaNC at -O0/-O1/-O2,
-- GC stress and (optionally) Native Dynamic.
--
-- usage:
--   lua5.4 quality/harness/run_corpus.lua [pattern] [options]
-- options:
--   --levels=0,1,2     optimization levels (default 0,1,2)
--   --gcstress=N      run the -O1 executable with LUANC_GCSTRESS=N (0 = off)
--   --dynamic         also compile/run corpus/dynamic/*.lua with --aot=dynamic
--   --reduce          delta-debug failing sources by lines
--   --json=PATH       write the machine report (default quality/reports/corpus-latest.json)
--   --md=PATH         write the markdown report (default quality/reports/corpus-latest.md)
--   --keep            keep the work directory (printed at the end)
--
-- A corpus program must be deterministic (sorted output, no os.time, no hash
-- order) and must print tagged lines: a mismatch then names the exact case.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { levels = { 0, 1, 2 }, gcstress = 0, dynamic = false, reduce = false, keep = false,
  update_baseline = false }
local pattern = nil
for _, a in ipairs(arg or {}) do
  local levels = a:match("^%-%-levels=(.+)$")
  local gs = a:match("^%-%-gcstress=(%d+)$")
  if levels then
    opts.levels = {}
    for n in levels:gmatch("%d+") do opts.levels[#opts.levels + 1] = tonumber(n) end
  elseif gs then opts.gcstress = tonumber(gs)
  elseif a == "--dynamic" then opts.dynamic = true
  elseif a == "--only-dynamic" then opts.only_dynamic = true
  elseif a == "--reduce" then opts.reduce = true
  elseif a == "--keep" then opts.keep = true
  elseif a == "--update-baseline" then opts.update_baseline = true
  elseif a:match("^%-%-baseline=") then opts.baseline = a:sub(12)
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:sub(1, 1) ~= "-" then pattern = a
  else error("unknown option " .. a) end
end

opts.json = opts.json or (lab.quality .. "/reports/corpus-latest.json")
opts.md = opts.md or (lab.quality .. "/reports/corpus-latest.md")
lab.mkdirp(lab.quality .. "/reports")
local work = lab.workdir("corpus")
lab.scratch = work
lab.mkdirp(work .. "/build")

local function list(dir)
  local files = {}
  local p = io.popen("ls " .. lab.shquote(dir) .. "/*.lua 2>/dev/null")
  if p then
    for line in p:lines() do files[#files + 1] = line end
    p:close()
  end
  table.sort(files)
  return files
end

-- One failing predicate for the reducer: same failure status as `want`.
local function make_predicate(file, level, want)
  return function(source)
    local probe = work .. "/reduce_probe.lua"
    lab.writefile(probe, source)
    local exe, err = lab.compile(probe, { level = level, outdir = work .. "/reduce_build" })
    if not exe then
      return want == "COMPILE_ERROR" and true or false
    end
    local rc, out, stderr = lab.run_exe(exe)
    local ref_rc, ref_out = table.unpack(want.reference)
    return lab.classify(ref_rc, ref_out, rc, out, stderr) == want.status
  end
end

-- Line-based delta debugging: delete chunks while the predicate holds.
local function reduce_lines(source, predicate)
  local lines = {}
  for line in (source .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local changed = true
  while changed do
    changed = false
    local chunk = math.max(1, math.floor(#lines / 2))
    while chunk >= 1 do
      local i = 1
      while i <= #lines do
        local candidate = {}
        for j = 1, #lines do
          if j < i or j >= i + chunk then candidate[#candidate + 1] = lines[j] end
        end
        if #candidate < #lines and predicate(table.concat(candidate, "\n") .. "\n") then
          lines = candidate
          changed = true
        else
          i = i + chunk
        end
        chunk = math.max(1, math.min(chunk, math.floor(#lines / 2) > 0 and math.floor(#lines / 2) or 1))
      end
      chunk = chunk // 2
    end
  end
  return table.concat(lines, "\n") .. "\n"
end

local results = {}
local function record(entry)
  results[#results + 1] = entry
  local tag = string.format("%-7s %-28s %s", entry.status, entry.file, entry.detail or "")
  print(tag)
end

local valid = (not opts.only_dynamic) and list(lab.quality .. "/corpus/valid") or {}
local dynamic = opts.dynamic and list(lab.quality .. "/corpus/dynamic") or {}

for _, file in ipairs(valid) do
  local name = file:match("([^/\\]+)%.lua$")
  if not pattern or name:find(pattern, 1, true) then
    local ref_rc, ref_out, ref_err = lab.reference_run(file)
    if lab.killed(ref_rc) then
      record({ file = name, level = "oracle", status = "ORACLE_ERROR",
        detail = "reference interpreter " .. lab.exit_label(ref_rc) .. " " .. ref_err:sub(1, 200) })
    else
      for _, level in ipairs(opts.levels) do
        local exe, err = lab.compile(file, { level = level, outdir = work .. "/build" })
        if not exe then
          record({ file = name, level = level, status = "COMPILE_ERROR", detail = err })
        else
          local rc, out, stderr = lab.run_exe(exe)
          local status, detail = lab.classify(ref_rc, ref_out, rc, out, stderr)
          record({ file = name, level = level, status = status, detail = detail, exe = exe })
          if status ~= "OK" and opts.reduce then
            local pred = make_predicate(file, level, {
              status = status, reference = { ref_rc, ref_out },
            })
            local source = lab.readfile(file)
            local minimal = reduce_lines(source, pred)
            local mpath = work .. "/min-" .. name .. "-O" .. level .. ".lua"
            lab.writefile(mpath, minimal)
            print("  reduced " .. #source .. " -> " .. #minimal .. " bytes: " .. mpath)
            record({ file = name, level = level, status = "REDUCED", detail = mpath })
          end
        end
      end
      if opts.gcstress > 0 then
        local exe, err = lab.compile(file, { level = 1, outdir = work .. "/build" })
        if not exe then
          record({ file = name, level = "gc" .. opts.gcstress, status = "COMPILE_ERROR", detail = err })
        else
          local rc, out, stderr = lab.run_exe(exe, { env = "LUANC_GCSTRESS=" .. opts.gcstress .. " " })
          local status, detail = lab.classify(ref_rc, ref_out, rc, out, stderr)
          record({ file = name, level = "gc" .. opts.gcstress, status = status, detail = detail, exe = exe })
        end
      end
    end
  end
end

-- Native Dynamic: these programs load code at run time; the reference
-- behavior is the interpreter's own `load`.
if opts.dynamic then
  local runtime = lab.luanc .. "/compiler/src/luanc/backend/c/runtime"
  local dyn_cache = work .. "/dyncache"
  lab.mkdirp(dyn_cache)
  for _, file in ipairs(dynamic) do
    local name = file:match("([^/\\]+)%.lua$")
    if not pattern or name:find(pattern, 1, true) then
      local ref_rc, ref_out, ref_err = lab.reference_run(file)
      if lab.killed(ref_rc) then
        record({ file = name, level = "oracle", status = "ORACLE_ERROR",
          detail = "reference interpreter " .. lab.exit_label(ref_rc) })
      else
        local exe, err = lab.compile(file, { level = 1, mode = "dynamic", outdir = work .. "/build" })
        if not exe then
          record({ file = name, level = "dynamic", status = "COMPILE_ERROR", detail = err })
        else
          local env = table.concat({
            "LUANC_BIN=" .. lab.shquote(lab.host_lua .. " " .. lab.luanc .. "/compiler/tools/luanc.lua"),
            "CC=cc",
            "LUANC_RUNTIME_DIR=" .. lab.shquote(runtime),
            "LUANC_DYNCACHE=" .. lab.shquote(dyn_cache),
          }, " ") .. " "
          local rc, out, stderr = lab.run_exe(exe, { env = env, timeout = 60 })
          local status, detail = lab.classify(ref_rc, ref_out, rc, out, stderr)
          record({ file = name, level = "dynamic", status = status, detail = detail, exe = exe })
        end
      end
    end
  end
end

-- Baseline: one "file<TAB>level<TAB>status[<TAB>signature]" per known
-- failure. A failure in the baseline is KNOWN (reported, not fatal); an
-- unlisted failure is NEW (fatal); a baseline entry that no longer fails is
-- FIXED/XPASS (reported). An optional 4th field must appear in the failure
-- detail (e.g. "signal 6"): a crash that changed signal is NEW, not KNOWN.
local baseline_path = opts.baseline or (lab.quality .. "/baseline.txt")
local known, known_sig, baseline_text = {}, {}, lab.readfile(baseline_path)
if baseline_text then
  for line in baseline_text:gmatch("[^\n]+") do
    if line:sub(1, 1) ~= "#" then
      local f, l, s, sig = line:match("^(.-)\t(.-)\t(.-)\t(.-)$")
      if not f then f, l, s = line:match("^(.-)\t(.-)\t(.-)$") end
      if f then
        local key = f .. "|" .. l .. "|" .. s
        known[key] = true
        known_sig[key] = sig
      end
    end
  end
end
local seen, new_failures, known_failures, fixed = {}, {}, {}, {}
-- Signature check: a baseline entry with a 4th field only matches when that
-- text is part of the failure detail.
local function signature_ok(key, detail)
  local sig = known_sig[key]
  return not sig or (detail or ""):find(sig, 1, true) ~= nil
end
local function lookup(key, detail)
  if known[key] and signature_ok(key, detail) then return key end
  -- Third capture is the failure status; the level is what "*" replaces.
  local f, _, s = key:match("^(.-)|(.-)|(.-)$")
  local wildcard = f .. "|*|" .. s
  if known[wildcard] and signature_ok(wildcard, detail) then return wildcard end
  return nil
end
for _, r in ipairs(results) do
  if r.status ~= "OK" and r.status ~= "REDUCED" then
    local key = r.file .. "|" .. tostring(r.level) .. "|" .. r.status
    local matched = lookup(key, r.detail)
    if matched then known_failures[#known_failures + 1] = r; seen[matched] = true
    else new_failures[#new_failures + 1] = r end
  end
end
local failing_here = {}
for _, r in ipairs(results) do
  if r.status ~= "OK" and r.status ~= "REDUCED" then
    failing_here[r.file .. "|" .. tostring(r.level)] = true
  end
end
for key in pairs(known) do
  -- Only an entry with no failure left is FIXED/XPASS: a changed failure is
  -- NEW, not a fix.
  if not seen[key] then
    local f, l = key:match("^(.-)|(.-)|")
    if not failing_here[f .. "|" .. l] then fixed[#fixed + 1] = key end
  end
end
table.sort(fixed)
if opts.update_baseline then
  local lines = { "# Known differential failures at the pinned commits.",
    "# Format: file<TAB>level<TAB>status. Update with --update-baseline." }
  local entries = {}
  for _, r in ipairs(results) do
    if r.status ~= "OK" and r.status ~= "REDUCED" then
      local sig = r.status == "CRASH" and (r.detail or ""):match("signal %d+") or nil
      entries[#entries + 1] = r.file .. "\t" .. tostring(r.level) .. "\t" .. r.status
        .. (sig and ("\t" .. sig) or "")
    end
  end
  table.sort(entries)
  for _, e in ipairs(entries) do lines[#lines + 1] = e end
  lab.writefile(baseline_path, table.concat(lines, "\n") .. "\n")
  print("baseline written: " .. baseline_path)
end

-- Report.
local summary = { total = #results, ok = 0, failed = #new_failures, known = #known_failures,
  fixed = #fixed, new_failed = #new_failures, by_status = {} }
for _, r in ipairs(results) do
  if r.status == "OK" or r.status == "REDUCED" then summary.ok = summary.ok + 1 end
  summary.by_status[r.status] = (summary.by_status[r.status] or 0) + 1
end
for _, r in ipairs(new_failures) do print("NEW   " .. r.file .. " " .. tostring(r.level) .. " " .. r.status) end
for _, r in ipairs(known_failures) do print("KNOWN " .. r.file .. " " .. tostring(r.level) .. " " .. r.status) end
for _, key in ipairs(fixed) do print("FIXED " .. key) end

local report = {
  pin = lab.pins(),
  reference = lab.reference,
  host_lua = lab.host_lua,
  levels = opts.levels,
  gcstress = opts.gcstress,
  dynamic = opts.dynamic,
  summary = summary,
  results = results,
}
lab.writefile(opts.json, json.encode(report) .. "\n")

local md = {}
md[#md + 1] = "# Differential corpus report\n"
md[#md + 1] = string.format("- Reference: `%s`; host: `%s`", lab.reference, lab.host_lua)
md[#md + 1] = string.format("- Pins: product `%s`, LuaNC `%s`",
  lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7))
md[#md + 1] = string.format("- Levels: %s; GC stress: %s; dynamic: %s",
  table.concat(opts.levels, ","), opts.gcstress > 0 and tostring(opts.gcstress) or "off",
  tostring(opts.dynamic))
md[#md + 1] = string.format("- Result: **%d checks, %d ok, %d new failures, %d known failures, %d fixed**\n",
  summary.total, summary.ok, summary.new_failed, summary.known, summary.fixed)
if summary.new_failed + summary.known > 0 then
  md[#md + 1] = "| Verdict | Status | File | Level | Detail |"
  md[#md + 1] = "| --- | --- | --- | --- | --- |"
  for _, r in ipairs(results) do
    if r.status ~= "OK" and r.status ~= "REDUCED" then
      local key = r.file .. "|" .. tostring(r.level) .. "|" .. r.status
      md[#md + 1] = string.format("| %s | %s | `%s` | %s | %s |", lookup(key, r.detail) and "KNOWN" or "NEW",
        r.status, r.file, tostring(r.level),
        (r.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 300))
    end
  end
  md[#md + 1] = ""
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")

print(string.format("\n%d checks, %d ok, %d new failures, %d known failures, %d fixed",
  summary.total, summary.ok, summary.new_failed, summary.known, summary.fixed))
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
os.exit(#new_failures == 0 and 0 or 1)
