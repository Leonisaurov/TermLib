-- Official-suite matrix for a revision: one row per file grouped by category,
-- with the pins the report was produced at. Reads a report written by
-- quality/oracle/run_official.lua (JSON with pin, summary and results).
--
-- usage: lua5.4 quality/scripts/official_matrix.lua REPORT.json [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local json = require("json")

local source, md_path
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-md=") then md_path = a:sub(6)
  elseif not a:match("^%-%-") then source = a end
end
if not source then error("usage: official_matrix.lua REPORT.json [--md=PATH]") end
local f = assert(io.open(source, "r"), "cannot read " .. source)
local report = assert(json.decode(f:read("a")), "not JSON: " .. source)
f:close()

local pin = report.pin or {}
local by_category = {}
for _, r in ipairs(report.results or {}) do
  local cat = r.category or "uncategorized"
  by_category[cat] = by_category[cat] or {}
  table.insert(by_category[cat], r)
end
local categories = {}
for cat in pairs(by_category) do categories[#categories + 1] = cat end
table.sort(categories)

local out = { "# Official Lua 5.4.9 matrix", "",
  string.format("- Product `%s`, LuaNC `%s`, level -O%s",
    tostring(pin.product or "?"):sub(1, 7), tostring(pin.luanc or "?"):sub(1, 7), tostring(report.level or "?")),
  "- Suite `lua-5.4.9-tests` (MIT, hash-verified, never edited); oracle: PUC Lua 5.4",
  string.format("- **%d files: %d pass, %d skip, %d known, %d NEW, %d XPASS**",
    report.summary.total or 0, report.summary.pass or 0, report.summary.skip or 0,
    report.summary.known or 0, report.summary.new or 0, report.summary.xpass or 0), "" }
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
local text = table.concat(out, "\n")
if md_path then
  local g = assert(io.open(md_path, "w"))
  g:write(text)
  g:close()
  print("written: " .. md_path)
else
  io.write(text)
end
