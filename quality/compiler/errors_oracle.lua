-- Investigate the official errors.lua oracle difference independently.
-- Runs the exact hash-verified Lua 5.4.9 errors.lua under PUC and under the
-- pinned LuaNC dynamic build, preserves raw stdout/stderr, classifies every
-- raw line difference, and applies the documented implementation-dependent
-- stack-depth normalization symmetrically. Never hides an assertion failure.
--
-- usage: lua5.4 quality/compiler/errors_oracle.lua [--timeout=900]
--          [--json=PATH] [--md=PATH]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { timeout = 900 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/errors-oracle.json")
opts.md = opts.md or (lab.quality .. "/reports/errors-oracle.md")
local stem = opts.json:gsub("%.json$", "")
local suite = lab.quality .. "/.work/official/lua-5.4.9-tests"
local src = suite .. "/errors.lua"
assert(io.open(src, "r"), "official suite not fetched: " .. src)
local work = lab.workdir("errors-oracle")
lab.scratch = work
lab.mkdirp(work .. "/build")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-48s %s", ok and "PASS" or "FAIL", id, detail or ""))
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function q(s) return lab.shquote(s) end
local STACK_LINE = "^%(expected stack overflow after %d+ calls%)$"
local function is_stack_line(line) return line:match(STACK_LINE) ~= nil end
local function normalize_stack_depth(text)
  local out = {}
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    if is_stack_line(line) then line = "(expected stack overflow after <implementation-dependent> calls)" end
    out[#out + 1] = line
  end
  return table.concat(out, "\n")
end
local function first_count(text)
  for line in (text or ""):gmatch("[^\n]+") do
    local n = line:match("^%(expected stack overflow after (%d+) calls%)$")
    if n then return tonumber(n) end
  end
  return nil
end
local function count_stack_lines(text)
  local n = 0
  for line in (text or ""):gmatch("[^\n]+") do if is_stack_line(line) then n = n + 1 end end
  return n
end
local function line_diff(ref, act)
  local a, b = {}, {}
  for l in (ref .. "\n"):gmatch("([^\n]*)\n") do a[#a + 1] = l end
  for l in (act .. "\n"):gmatch("([^\n]*)\n") do b[#b + 1] = l end
  local diffs = {}
  local n = math.max(#a, #b)
  for i = 1, n do
    if a[i] ~= b[i] then
      diffs[#diffs + 1] = { line = i, ref = a[i] or "<missing>", got = b[i] or "<missing>" }
    end
  end
  return diffs
end

-- PUC reference (suite cwd, raw output saved).
local ref_rc, ref_out, ref_err = lab.exec(q(lab.reference) .. " errors.lua",
  { timeout = 180, cwd = suite })
write(stem .. "-raw-ref.stdout", ref_out or "")
write(stem .. "-raw-ref.stderr", ref_err or "")
check("reference.exit-0-assertions-pass", ref_rc == 0, string.format("rc=%d", ref_rc))

-- Candidate dynamic build.
local exe, cerr = lab.compile(src, { level = 1, mode = "dynamic", outdir = work .. "/build",
  timeout = 300 })
if not exe then
  check("candidate.compile", false, tostring(cerr or ""):gsub("%s+", " "):sub(1, 240))
  write(opts.json, json.encode({ checks = checks }) .. "\n")
  os.exit(1)
end
check("candidate.compile", true, exe:match("([^/]+)$") or exe)
local env = table.concat({
  "TMPDIR=" .. q(work .. "/build"),
  "HOME=" .. q(work .. "/home"),
  "XDG_CACHE_HOME=" .. q(work .. "/xdg"),
  "LUANC_DYNCACHE=" .. q(work .. "/dyncache"),
  "LUANC_RUNTIME_DIR=" .. q(lab.luanc .. "/compiler/src/luanc/backend/c/runtime"),
  "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(lab.luanc .. "/compiler/tools/luanc.lua")),
}, " ")
local act_rc, act_out, act_err = lab.exec("env " .. env .. " timeout -k 5 " .. opts.timeout .. " " .. q(exe),
  { timeout = opts.timeout + 30, cwd = suite })
write(stem .. "-raw-luanc.stdout", act_out or "")
write(stem .. "-raw-luanc.stderr", act_err or "")
check("candidate.exit-0-assertions-pass", act_rc == 0 and act_out ~= nil,
  string.format("rc=%d timeout=%s", act_rc, tostring(act_rc == 124)))

local ref_stdout, act_stdout = ref_out or "", act_out or ""
local diffs = line_diff(ref_stdout, act_stdout)
local only_stack = #diffs > 0
for _, d in ipairs(diffs) do
  if not (is_stack_line(d.ref) and is_stack_line(d.got)) then only_stack = false end
end
if #diffs == 0 then only_stack = true end
local normalized_equal = normalize_stack_depth(ref_stdout) == normalize_stack_depth(act_stdout)
check("raw-diff-only-implementation-stack-depth", only_stack,
  string.format("diff_lines=%d first=%s", #diffs,
    #diffs > 0 and string.format("%d ref=%q got=%q", diffs[1].line, diffs[1].ref, diffs[1].got) or "none"))
check("normalized-comparison-equal", normalized_equal,
  "rule: both sides substitute exact line '(expected stack overflow after <N> calls)'")
check("raw-outputs-preserved", io.open(stem .. "-raw-ref.stdout", "r") ~= nil
  and io.open(stem .. "-raw-luanc.stdout", "r") ~= nil,
  stem .. "-raw-{ref,luanc}.{stdout,stderr}")

local ref_count, act_count = first_count(ref_stdout), first_count(act_stdout)
local stack_ref, stack_act = count_stack_lines(ref_stdout), count_stack_lines(act_stdout)
local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
write(opts.json, json.encode({
  pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  reference = { exit_code = ref_rc, stdout_bytes = #ref_stdout, stack_count = ref_count,
    stack_lines = stack_ref, raw_stdout = stem .. "-raw-ref.stdout", raw_stderr = stem .. "-raw-ref.stderr" },
  candidate = { exit_code = act_rc, stdout_bytes = #act_stdout, stack_count = act_count,
    stack_lines = stack_act, raw_stdout = stem .. "-raw-luanc.stdout", raw_stderr = stem .. "-raw-luanc.stderr" },
  diffs = diffs, only_implementation_stack_depth = only_stack,
  normalization_rule = "replace exact lines matching " .. STACK_LINE ..
    " on both reference and candidate sides; any other difference remains a failure",
  summary = { total = #checks, pass = pass, fail = fail }, checks = checks,
}) .. "\n")
local md = { "# Official errors.lua oracle investigation", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Reference exit: %d (PUC stack-depth count: %s, lines: %d)", ref_rc,
    tostring(ref_count), stack_ref),
  string.format("- LuaNC exit: %d (stack-depth count: %s, lines: %d)", act_rc,
    tostring(act_count), stack_act),
  string.format("- Raw differing lines: **%d**; only implementation-dependent stack-depth lines: **%s**; normalized equal: **%s**",
    #diffs, tostring(only_stack), tostring(normalized_equal)),
  "- Raw stdout/stderr preserved as " .. stem .. "-raw-{ref,luanc}.{stdout,stderr}.", "",
  "## Classification", "",
  "The official test prints `(expected stack overflow after N calls)` after it",
  "recursively triggers a catchable stack overflow. The Lua 5.4 reference manual",
  "does not specify a maximum recursion depth or C-call stack size; a recursion",
  "limit is implementation-dependent. Both runs exit 0 and every assertion",
  "passes. The normalization rule replaces only exact lines matching",
  "`" .. STACK_LINE .. "` symmetrically on both sides; any other line or exit",
  "difference remains a failure. This is not a semantic assertion waiver and",
  "does not change historical Q9/Q11 baselines.", "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 240))
end
if #diffs > 0 then
  md[#md + 1] = ""
  md[#md + 1] = "## Raw differing lines (first 10)"
  md[#md + 1] = ""
  md[#md + 1] = "| Line | PUC | LuaNC |"
  md[#md + 1] = "| ---: | --- | --- |"
  for i = 1, math.min(10, #diffs) do
    local d = diffs[i]
    md[#md + 1] = string.format("| %d | `%s` | `%s` |", d.line,
      d.ref:gsub("|", "\\|"), d.got:gsub("|", "\\|"))
  end
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("counts: PUC=%s LuaNC=%s diff_lines=%d only_stack=%s normalized=%s",
  tostring(ref_count), tostring(act_count), #diffs, tostring(only_stack), tostring(normalized_equal)))
os.exit((fail == 0 and only_stack and normalized_equal) and 0 or 1)
