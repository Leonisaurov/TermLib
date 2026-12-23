-- Acceptance gate: reads the JSON reports of THIS run (never historical ones)
-- and decides whether the campaign passes. Campaign steps run with
-- continue-on-error so the gate sees every report; a missing report is a
-- failure, because an unexecuted check is never a PASS.
--
-- usage: lua5.4 quality/scripts/gate.lua --reports=DIR --profile=quick|standard|deep
--                                     [--g11] [--official-all]
--
-- Blocking: corpus/repro/ official NEW failures, audit FAILs, PTY FAILs,
-- fuzz CRASH/SANITIZER/INTERNAL, a missing expected report.
-- Reported, not blocking: XPASS entries (must be triaged and promoted) and
-- ordinary fuzz diffs (exploratory, triaged in FINDINGS).
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local json = require("json")

local opts = { profile = "quick" }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-reports=") then opts.reports = a:sub(11)
  elseif a:match("^%-%-profile=") then opts.profile = a:sub(11)
  elseif a == "--g11" then opts.g11 = true
  elseif a == "--interop" then opts.interop = true
  elseif a == "--official-all" then opts.official_all = true
  elseif a == "--official-dynamic" then opts.official_dynamic = true
  else error("unknown option " .. a) end
end
if not opts.reports then error("--reports=DIR is required") end

local failures, notes, xpasses = {}, {}, {}

local function load(name)
  local f = io.open(opts.reports .. "/" .. name, "r")
  if not f then return nil, "report missing: " .. name end
  local data = f:read("a")
  f:close()
  local value, err = json.decode(data)
  if not value then return nil, name .. ": " .. tostring(err) end
  return value
end

local function expect(name, rule)
  local report, err = load(name)
  if not report then failures[#failures + 1] = err return end
  rule(report, name)
end

local function check_zero(field, label)
  return function(report, name)
    local n = report.summary and report.summary[field]
    if n == nil then failures[#failures + 1] = name .. ": no summary." .. field
    elseif n ~= 0 then failures[#failures + 1] = string.format("%s: %d %s", name, n, label) end
    if report.summary then
      local xp = (report.summary.xpass or 0) + (report.summary.fixed or 0)
      if xp > 0 then
        xpasses[#xpasses + 1] = string.format("%s: %d XPASS (triage and promote)", name, xp)
      end
    end
  end
end

local function audits(name)
  return function(report)
    local s = report.summary or {}
    if (s.fail or 0) > 0 then
      local failed = {}
      for _, c in ipairs(report.checks or {}) do
        if c.ok == false then failed[#failed + 1] = c.id end
      end
      failures[#failures + 1] = string.format("%s: %d FAIL (%s)", name, s.fail, table.concat(failed, ", "))
    end
  end
end

local function pty(name)
  return function(report)
    local s = report.summary or {}
    if (s.fail or 0) > 0 then failures[#failures + 1] = string.format("%s: %d PTY FAIL", name, s.fail) end
  end
end

-- Fuzz is exploratory for ordinary diffs, blocking for memory/abort classes.
local function fuzz(name)
  return function(report)
    local blocking, other = {}, 0
    for _, r in ipairs(report.results or {}) do
      local st = r.status or ""
      if st == "CRASH" or st == "SANITIZER" or st == "INTERNAL" or st == "TIMEOUT"
        or st == "UNEXPECTED_EXIT" or st == "BAD_DIAG" then
        blocking[#blocking + 1] = string.format("seed %s %s %s", tostring(r.seed), st, r.level or "")
      elseif st ~= "OK" and st ~= "REDUCED" and st ~= "ACCEPTED" and st ~= "CLEAN_REJECT"
        and st ~= "DIAG_FORMAT" and st ~= "GENERATOR_ERROR" then
        other = other + 1
      end
    end
    if #blocking > 0 then
      failures[#failures + 1] = name .. ": " .. table.concat(blocking, "; ")
    end
    if other > 0 then
      notes[#notes + 1] = string.format("%s: %d exploratory diff(s), triage in FINDINGS", name, other)
    end
  end
end

if opts.profile == "quick" then
  expect("corpus-quick.json", check_zero("new_failed", "new corpus failures"))
  expect("repro-quick.json", check_zero("new", "new reproduction failures"))
else
  expect("corpus-standard.json", check_zero("new_failed", "new corpus failures"))
  expect("repro-standard.json", check_zero("new", "new reproduction failures"))
  expect("native-audit.json", audits("native-audit.json"))
  expect("security-audit.json", audits("security-audit.json"))
  expect("luamake-audit.json", audits("luamake-audit.json"))
  expect("official-standard.json", check_zero("new", "NEW official-suite results"))
  expect("pty-audit.json", pty("pty-audit.json"))
  expect("provenance.json", function() end)
end

if opts.profile == "deep" then
  expect("fuzz-valid.json", fuzz("fuzz-valid.json"))
  expect("fuzz-invalid.json", fuzz("fuzz-invalid.json"))
  if opts.official_all then
    expect("official-all-strict.json", check_zero("new", "NEW official-suite results (full, strict AOT)"))
    if opts.official_dynamic then
      expect("official-all-dynamic.json", check_zero("new", "NEW official-suite results (full, Native Dynamic)"))
    end
  end
  -- Native Dynamic corpus: exploratory while it has no baseline, but a
  -- crash or a sanitizer report always blocks.
  local dyn, dyn_err = load("corpus-dynamic.json")
  if not dyn then
    notes[#notes + 1] = dyn_err
  else
    for _, r in ipairs(dyn.results or {}) do
      if r.status == "CRASH" or r.status == "SANITIZER" then
        failures[#failures + 1] = string.format("corpus-dynamic.json: %s %s", r.file, r.status)
      end
    end
    local n = dyn.summary and dyn.summary.new_failed or 0
    if n > 0 then
      notes[#notes + 1] = string.format("corpus-dynamic.json: %d new dynamic failure(s), triage in FINDINGS", n)
    end
  end
  -- perf is exploratory: a missing report is noted, not fatal.
  local perf, err = load("perf.json")
  if not perf then notes[#notes + 1] = err
  else
    local bad = 0
    for _, r in ipairs(perf.results or {}) do
      if r.valid == false then bad = bad + 1 end
    end
    if bad > 0 then notes[#notes + 1] = string.format("perf.json: %d MISMATCH engine results (excluded from timing)", bad) end
  end
end

-- Campaign steps recorded by quality/scripts/record.sh: their status file is
-- the evidence. A missing status is a failure (the step never ran).
local function status(name)
  local f = io.open(opts.reports .. "/" .. name .. ".status", "r")
  if not f then
    failures[#failures + 1] = "campaign not executed: " .. name
    return
  end
  local code = tonumber((f:read("a") or ""):match("%-?%d+"))
  f:close()
  if code ~= 0 then
    failures[#failures + 1] = string.format("campaign failed: %s (exit %s)", name, tostring(code))
  end
end

status("termlib-suite")
if opts.profile == "deep" then
  status("luanc-pty-timeout")
  status("luanc-pty-build")
  for _, app in ipairs({ "notes", "files", "monitor", "dbexplorer", "logviewer", "studio" }) do
    status("luanc-pty-" .. app)
  end
end
if opts.g11 then
  status("g11-native-distribution")
  status("g11-native-contract")
  status("g11-pty-build")
  for _, app in ipairs({ "notes", "files", "monitor", "dbexplorer", "logviewer", "studio" }) do
    status("g11-pty-" .. app)
  end
  status("g11-studio-e2e")
  status("g11-terminals")
  status("g11-soak-luamake")
  status("g11-soak")
end
if opts.interop then
  status("interop-suite")
  status("interop-audit")
  status("interop-suite-regressions")
end

print("== acceptance gate (" .. opts.profile .. (opts.g11 and ", g11" or "") .. ")")
for _, x in ipairs(xpasses) do print("XPASS  " .. x) end
for _, n in ipairs(notes) do print("NOTE   " .. n) end
for _, f in ipairs(failures) do print("BLOCK  " .. f) end
if #failures == 0 then
  print("ACCEPTED: no blocking failure")
  os.exit(0)
end
print(string.format("REJECTED: %d blocking failure(s)", #failures))
os.exit(1)
