-- Minimal-reproduction runner for the inherited findings (Q1).
--
-- Each case in quality/repro/cases/ starts with header comments:
--   -- qa: QA-001        stable identifier
--   -- kind: run         run | diag (default run)
--   -- repeat: 5         repetitions (nondeterministic findings), default 1
--
-- For every case, tree and level it records the classification:
--   kind=run   PUC Lua 5.4 is the oracle: OK only when exit code and stdout
--              match; COMPILE_ERROR/CRASH/TIMEOUT/SANITIZER otherwise.
--   kind=diag  the compiler must reject the file and the diagnostic must
--              carry the documented :line:col: (DIAG_NO_COL is the finding).
-- A case whose repeated runs disagree is FLAKY (some OK) or UNSTABLE
-- (several distinct failures), never silently averaged.
--
-- usage:
--   lua5.4 quality/repro/run.lua [--tree=LABEL=PATH]... [--levels=0,1,2]
--     [--repeat=N] [--json=PATH] [--md=PATH] [--baseline=PATH] [--keep]
--
-- Default tree: current=<quality/.work/luanc>. Compare G5 and G6 with:
--   lua5.4 quality/repro/run.lua --tree=G5=$PWD/quality/.work/luanc-g5 \
--     --tree=G6=$PWD/quality/.work/luanc --levels=1

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { levels = { 1 }, trees = {}, repeat_n = nil, keep = false }
for _, a in ipairs(arg or {}) do
  local tree = a:match("^%-%-tree=(.+)$")
  local levels = a:match("^%-%-levels=(.+)$")
  local rep = a:match("^%-%-repeat=(%d+)$")
  if tree then
    local label, path = tree:match("^([^=]+)=(.*)$")
    if not label then error("--tree needs LABEL=PATH, got " .. a) end
    opts.trees[#opts.trees + 1] = { label = label, path = path }
  elseif levels then
    opts.levels = {}
    for n in levels:gmatch("%d+") do opts.levels[#opts.levels + 1] = tonumber(n) end
  elseif rep then opts.repeat_n = tonumber(rep)
  elseif a == "--keep" then opts.keep = true
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:match("^%-%-baseline=") then opts.baseline = a:sub(12)
  elseif a:match("^%-%-only=(.+)$") then opts.only = a:sub(8)
  else error("unknown option " .. a) end
end
if #opts.trees == 0 then
  opts.trees[1] = { label = "current", path = lab.luanc }
end
opts.json = opts.json or (lab.quality .. "/reports/repro.json")
opts.md = opts.md or (lab.quality .. "/reports/repro.md")

local work = lab.workdir("repro")
lab.scratch = work
lab.mkdirp(work .. "/build")

local function parse_case(path)
  local data = lab.readfile(path) or ""
  local case = { path = path, kind = "run", repeat_n = 1 }
  for line in data:gmatch("[^\n]+") do
    if not line:match("^%-%-") then break end
    local key, value = line:match("^%-%- ([%w_-]+): (.*)$")
    if key == "qa" then case.qa = value
    elseif key == "kind" then case.kind = value
    elseif key == "repeat" then case.repeat_n = tonumber(value) or 1
    elseif key == "severity" then case.severity = value
    elseif key == "summary" then case.summary = value end
  end
  case.qa = case.qa or path:match("([^/\\]+)%.lua$")
  return case
end

local function cases()
  local list = {}
  local p = io.popen("ls " .. lab.shquote(lab.quality .. "/repro/cases") .. "/*.lua 2>/dev/null")
  for line in p:lines() do list[#list + 1] = line end
  p:close()
  table.sort(list)
  local out = {}
  for _, path in ipairs(list) do
    local case = parse_case(path)
    if not opts.only or case.qa:find(opts.only, 1, true) then out[#out + 1] = case end
  end
  return out
end

local function aggregate(outcomes)
  local counts, order = {}, {}
  for _, o in ipairs(outcomes) do
    if not counts[o.status] then order[#order + 1] = o.status end
    counts[o.status] = (counts[o.status] or 0) + 1
  end
  local n_ok = counts.OK or 0
  if #order == 1 then return order[1], outcomes[1].detail or "" end
  if n_ok > 0 and n_ok < #outcomes then
    return "FLAKY", string.format("%d/%d runs OK; statuses %s", n_ok, #outcomes, table.concat(order, ","))
  end
  return "UNSTABLE", "statuses " .. table.concat(order, ",")
end

local results = {}
for _, case in ipairs(cases()) do
  local source = lab.readfile(case.path) or ""
  local ref = nil
  if case.kind == "run" then
    local dir = work .. "/" .. case.qa .. "-ref"
    lab.mkdirp(dir)
    local rc, out, err = lab.reference_run(case.path, { cwd = dir })
    ref = { rc = rc, out = out, err = err }
    if lab.killed(rc) then
      print(string.format("%-12s %-8s %s", "ORACLE_ERROR", case.qa, lab.exit_label(rc) .. " " .. err:sub(1, 120)))
      results[#results + 1] = { qa = case.qa, tree = "oracle", level = "-", status = "ORACLE_ERROR",
        detail = lab.exit_label(rc), severity = case.severity, summary = case.summary }
      goto continue
    end
  end
  for _, tree in ipairs(opts.trees) do
    for _, level in ipairs(opts.levels) do
      lab.luanc = tree.path
      local dir = string.format("%s/%s-%s-O%d", work, case.qa, tree.label, level)
      lab.mkdirp(dir)
      lab.scratch = dir
      local outcomes = {}
      local repeats = opts.repeat_n or case.repeat_n
      for _ = 1, repeats do
        if case.kind == "diag" then
          local exe, err = lab.compile(case.path, { level = level, outdir = dir .. "/build" })
          if exe then
            outcomes[#outcomes + 1] = { status = "DIAG_UNEXPECTED_PASS", detail = "compiler accepted the file" }
          else
            local msg = (err or ""):match("luanc: [^\n]*")
              or ((err or ""):gsub("%s+", " "))
            local has_col = msg:match("^luanc: @?.-:%d+:%d+:") ~= nil
            -- A located diagnostic is the correct behaviour for this case:
            -- only an unlocated one is the failure (QA-010).
            outcomes[#outcomes + 1] = { status = has_col and "OK" or "DIAG_NO_COL",
              detail = msg:sub(1, 200) }
          end
        else
          local exe, err = lab.compile(case.path, { level = level, outdir = dir .. "/build" })
          if not exe then
            outcomes[#outcomes + 1] = { status = "COMPILE_ERROR", detail = (err or ""):gsub("%s+", " "):sub(1, 240) }
          else
            local rc, out, stderr = lab.run_exe(exe)
            local status, detail = lab.classify(ref.rc, ref.out, rc, out, stderr)
            outcomes[#outcomes + 1] = { status = status, detail = detail }
          end
        end
      end
      local status, detail = aggregate(outcomes)
      local entry = { qa = case.qa, tree = tree.label, level = level, status = status,
        detail = detail, repeats = repeats, severity = case.severity, summary = case.summary,
        reference = ref and { rc = ref.rc, out = ref.out:sub(1, 300) } or nil }
      results[#results + 1] = entry
      print(string.format("%-14s %-8s %-4s O%d  %s", status, case.qa, tree.label, level, detail:sub(1, 120)))
    end
  end
  ::continue::
end

-- Baseline: "QA-ID<TAB>level<TAB>status"; level "*" is any level. Independent
-- of the tree label so the same baseline serves every revision compared.
local known, listed_any = {}, {}
if opts.baseline then
  for line in (lab.readfile(opts.baseline) or ""):gmatch("[^\n]+") do
    if line:sub(1, 1) ~= "#" then
      local qa, level, status = line:match("^(.-)\t(.-)\t(.-)$")
      if qa then
        known[qa .. "|" .. level .. "|" .. status] = true
        listed_any[qa .. "|" .. level] = true
      end
    end
  end
end
local function verdict(r)
  local listed = known[r.qa .. "|" .. r.level .. "|" .. r.status]
    or known[r.qa .. "|*|" .. r.status]
  if r.status == "OK" then
    -- A case that was listed as failing and now passes is an XPASS: it must
    -- be triaged and promoted, never silently counted as a plain pass.
    if listed_any[r.qa .. "|" .. r.level] or listed_any[r.qa .. "|*"] then return "XPASS" end
    return "PASS"
  end
  if not opts.baseline then return r.status end
  if listed then return "KNOWN" end
  return "NEW"
end
local summary = { total = #results, by_status = {}, new = 0, known = 0, pass = 0, xpass = 0 }
for _, r in ipairs(results) do
  r.verdict = verdict(r)
  summary.by_status[r.status] = (summary.by_status[r.status] or 0) + 1
  if r.verdict == "PASS" then summary.pass = summary.pass + 1
  elseif r.verdict == "XPASS" then summary.xpass = summary.xpass + 1
  elseif r.verdict == "KNOWN" then summary.known = summary.known + 1
  elseif r.verdict == "NEW" then summary.new = summary.new + 1 end
end

lab.writefile(opts.json, json.encode({
  pin = lab.pins(),
  trees = opts.trees, levels = opts.levels, reference = lab.reference,
  summary = summary, results = results,
}) .. "\n")

local md = { "# Inherited findings: minimal reproductions", "",
  string.format("- Pins: product `%s`; trees: %s; oracle `%s`",
    lab.pins().product:sub(1, 7),
    (function()
      local t = {}
      for _, tr in ipairs(opts.trees) do t[#t + 1] = tr.label .. "=`" .. tr.path .. "`" end
      return table.concat(t, ", ")
    end)(), lab.reference),
  string.format("- Result: **%d checks, %d pass, %d XPASS, %d known failures, %d new**",
    summary.total, summary.pass, summary.xpass, summary.known, summary.new), "",
  "| Verdict | QA | Tree | Level | Status | Detail |", "| --- | --- | --- | --- | --- | --- |" }
for _, r in ipairs(results) do
  md[#md + 1] = string.format("| %s | %s | %s | O%s | %s | %s |", r.verdict, r.qa, r.tree,
    tostring(r.level), r.status, (r.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 200))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")

print(string.format("\n%d checks, %d pass, %d XPASS, %d known failures, %d new",
  summary.total, summary.pass, summary.xpass, summary.known, summary.new))
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
os.exit(summary.new == 0 and 0 or 1)
