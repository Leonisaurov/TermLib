-- Official-suite matrix for a revision: one row per file grouped by category,
-- with the pins the report was produced at. Reads reports written by
-- quality/oracle/run_official.lua (JSON with pin, mode, summary and results).
--
-- With several reports (e.g. strict AOT and Native Dynamic of the same pin) it
-- adds a cross-mode section: a file that only passes in dynamic mode is
-- *incompatible with the strict AOT contract*, not a pass; a file that passes
-- in strict but fails in dynamic is a dynamic-mode regression.
--
-- usage: lua5.4 quality/scripts/official_matrix.lua REPORT.json [REPORT2.json ...]
--          [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local json = require("json")

local sources, md_path = {}, nil
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-md=") then md_path = a:sub(6)
  elseif not a:match("^%-%-") then sources[#sources + 1] = a end
end
if #sources == 0 then error("usage: official_matrix.lua REPORT.json [REPORT2.json ...] [--md=PATH]") end

local reports = {}
for _, source in ipairs(sources) do
  local f = assert(io.open(source, "r"), "cannot read " .. source)
  local report = assert(json.decode(f:read("a")), "not JSON: " .. source)
  f:close()
  report.mode = report.mode or "strict"
  -- A label per report: the mode, disambiguated if the same mode repeats.
  local label, n, used = report.mode, 2, {}
  for _, other in ipairs(reports) do used[other.label or other.mode] = true end
  while used[label] do label = report.mode .. "-" .. n; n = n + 1 end
  report.label = label
  reports[#reports + 1] = report
end

local out = { "# Official Lua 5.4.9 matrix", "" }
local pin = reports[1].pin or {}
out[#out + 1] = string.format("- Product `%s`, LuaNC `%s`, level -O%s",
  tostring(pin.product or "?"):sub(1, 7), tostring(pin.luanc or "?"):sub(1, 7),
  tostring(reports[1].level or "?"))
out[#out + 1] = "- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4"
out[#out + 1] = "- Modes: " .. table.concat((function()
  local t = {}
  for _, r in ipairs(reports) do t[#t + 1] = r.label end
  return t
end)(), ", ")
for _, r in ipairs(reports) do
  out[#out + 1] = string.format("  - `%s`: **%d files: %d pass, %d skip, %d known, %d NEW, %d XPASS**",
    r.label, r.summary.total or 0, r.summary.pass or 0, r.summary.skip or 0,
    r.summary.known or 0, r.summary.new or 0, r.summary.xpass or 0)
end
out[#out + 1] = ""

-- Cross-mode view, only when there is more than one mode.
if #reports > 1 then
  local by_file, order = {}, {}
  for _, r in ipairs(reports) do
    for _, res in ipairs(r.results or {}) do
      if not by_file[res.file] then by_file[res.file] = {}; order[#order + 1] = res.file end
      by_file[res.file][r.label] = res
    end
  end
  table.sort(order)
  local groups = {
    complete = {}, dynamic_only = {}, dynamic_regression = {},
    timeout = {}, environment = {}, excluded = {}, fails = {},
  }
  local function is_pass(x) return x and x.status == "PASS" end
  local function is_skip(x) return x and (x.status == "SKIP" or x.status == "EXCLUDED") end
  for _, file in ipairs(order) do
    local m = by_file[file]
    local strict, dynamic = m.strict or m[reports[1].label], m.dynamic
    local any_timeout, any_skip, any_excluded = false, false, false
    for _, x in pairs(m) do
      if x.status == "TIMEOUT" then any_timeout = true end
      if x.status == "SKIP" then any_skip = true end
      if x.status == "EXCLUDED" then any_excluded = true end
    end
    local key
    if any_excluded then key = "excluded"
    elseif any_skip and not (is_pass(strict) or is_pass(dynamic)) then key = "environment"
    elseif any_timeout then key = "timeout"
    elseif dynamic and is_pass(strict) and not is_pass(dynamic) then key = "dynamic_regression"
    elseif dynamic and not is_pass(strict) and is_pass(dynamic) then key = "dynamic_only"
    elseif is_pass(strict) and (not dynamic or is_pass(dynamic)) then key = "complete"
    else key = "fails" end
    table.insert(groups[key], file)
  end
  local function block(title, files, note)
    out[#out + 1] = "## " .. title .. " (" .. #files .. ")"
    if note then out[#out + 1] = ""; out[#out + 1] = note end
    out[#out + 1] = ""
    if #files > 0 then
      out[#out + 1] = "| File | " .. (function()
        local t = {}
        for _, r in ipairs(reports) do t[#t + 1] = r.label end
        return table.concat(t, " | ")
      end)() .. " |"
      out[#out + 1] = "| --- |" .. string.rep(" --- |", #reports)
      for _, file in ipairs(files) do
        local cells = {}
        for _, r in ipairs(reports) do
          local x = by_file[file][r.label]
          cells[#cells + 1] = x and (x.status .. (x.verdict and x.verdict ~= x.status and (" (" .. x.verdict .. ")") or "")) or "not run"
        end
        out[#out + 1] = "| `" .. file .. "` | " .. table.concat(cells, " | ") .. " |"
      end
    end
    out[#out + 1] = ""
  end
  block("Fully passed in every mode", groups.complete)
  block("Passes only with Native Dynamic (strict mode does not pass them)", groups.dynamic_only,
    "Native Dynamic runs these files and strict does not (the AOT contract rejects a run-time chunk, or a module is missing); not a strict pass.")
  block("Passes in strict AOT but fails in Native Dynamic", groups.dynamic_regression,
    "A dynamic-mode regression: the chunk loader path fails where ahead-of-time code works.")
  block("Fails in every mode", groups.fails)
  block("Timeout", groups.timeout)
  block("SKIP: the oracle itself cannot run the file here (environment)", groups.environment)
  block("Excluded on purpose", groups.excluded)
end

-- Per-mode detail by the report's own category.
for _, report in ipairs(reports) do
  out[#out + 1] = "# Detail: " .. report.label .. " mode"
  out[#out + 1] = ""
  local by_category = {}
  for _, r in ipairs(report.results or {}) do
    local cat = r.category or "uncategorized"
    by_category[cat] = by_category[cat] or {}
    table.insert(by_category[cat], r)
  end
  local categories = {}
  for cat in pairs(by_category) do categories[#categories + 1] = cat end
  table.sort(categories)
  for _, cat in ipairs(categories) do
    local rows = by_category[cat]
    table.sort(rows, function(a, b) return a.file < b.file end)
    out[#out + 1] = "## " .. cat .. string.format(" (%d)", #rows)
    out[#out + 1] = ""
    out[#out + 1] = "| File | Verdict | Status | Detail |"
    out[#out + 1] = "| --- | --- | --- | --- |"
    for _, r in ipairs(rows) do
      out[#out + 1] = string.format("| `%s` | %s | %s | %s |", r.file, r.verdict or "-", r.status,
        (r.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 160))
    end
    out[#out + 1] = ""
  end
end
local text = table.concat(out, "\n")
if md_path then
  local g = assert(io.open(md_path, "w"))
  g:write(text)
  g:close()
  print("written: " .. md_path)
else
  io.write(text)
end
