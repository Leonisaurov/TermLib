-- Adapt the official Lua 5.4 test suite to the differential oracle.
--
-- For every selected file:
--   1. run it with PUC Lua 5.4 in the suite directory (never edited);
--      a file that does not pass there is SKIP, not a LuaNC result;
--   2. compile it with the real LuaNC CLI and run the native executable;
--   3. PASS only when the native run exits 0 with the oracle's stdout.
--
-- usage: lua5.4 quality/oracle/run_official.lua [--all] [--files=a,b,c]
--          [--json=PATH] [--md=PATH] [--level=N] [--keep]
-- Requires quality/oracle/fetch_official.sh to have run first.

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

-- The official suite is a test of the whole interpreter: it creates code at
-- run time, so the dynamic mode (where the loader exists) is the honest
-- configuration.  Strict AOT is still available with --mode=strict.
local opts = { level = 1, files = nil, keep = false, mode = "strict" }
for _, a in ipairs(arg or {}) do
  if a == "--all" then opts.files = "ALL"
  elseif a:match("^%-%-files=") then opts.files = a:sub(9)
  elseif a:match("^%-%-level=(%d)") then opts.level = tonumber(a:sub(9))
  elseif a:match("^%-%-mode=") then opts.mode = a:sub(8)
  elseif a == "--keep" then opts.keep = true
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/official-latest.json")
opts.md = opts.md or (lab.quality .. "/reports/official-latest.md")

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
      local exe, err = lab.compile(path, { level = opts.level, mode = opts.mode,
        outdir = work .. "/build" })
      if not exe then
        record({ file = name, status = "COMPILE_ERROR", detail = err:gsub("%s+", " "):sub(1, 300) })
      else
        local rc, out, stderr = lab.run_exe(exe, { cwd = suite, timeout = 120 })
        if rc == 124 then
          record({ file = name, status = "TIMEOUT", detail = "native run exceeded 120s" })
        elseif rc >= 128 then
          record({ file = name, status = "CRASH", detail = lab.exit_label(rc) })
        elseif rc ~= 0 then
          record({ file = name, status = "FAIL",
            detail = "exit " .. rc .. ": " .. stderr:gsub("%s+$", ""):sub(1, 240) })
        elseif out ~= ref_out then
          local line, r, g = lab.first_diff(ref_out, out)
          record({ file = name, status = "PASS_STDOUT_DIFF",
            detail = string.format("line %d ref=%q got=%q", line or 0, r or "", g or "") })
        else
          record({ file = name, status = "PASS" })
        end
      end
    end
  end
end

local summary = { total = #results, pass = 0, skip = 0, failed = 0, by_status = {} }
for _, r in ipairs(results) do
  summary.by_status[r.status] = (summary.by_status[r.status] or 0) + 1
  if r.status == "PASS" then summary.pass = summary.pass + 1
  elseif r.status == "SKIP" then summary.skip = summary.skip + 1
  else summary.failed = summary.failed + 1 end
end
lab.writefile(opts.json, json.encode({
  pin = lab.pins(),
  suite = { version = "lua-5.4.9-tests", sha256 = "7d971845f545ffc09fbb3128a86b2c6524161c70d0fdf0154a16e8c00c343fca" },
  level = opts.level, summary = summary, results = results,
}) .. "\n")

local md = { "# Official Lua 5.4.9 suite adapted to LuaNC", "",
  string.format("- Pins: product `%s`, LuaNC `%s`; oracle `lua5.4`; level -O%d",
    lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7), opts.level),
  "- Suite: `lua-5.4.9-tests` (MIT, fetched, hash-verified, never edited)",
  string.format("- Result: **%d files, %d pass, %d skip, %d failed**",
    summary.total, summary.pass, summary.skip, summary.failed), "",
  "| Status | File | Detail |", "| --- | --- | --- |" }
for _, r in ipairs(results) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", r.status, r.file,
    (r.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 240))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")

print(string.format("\n%d files, %d pass, %d skip, %d failed", summary.total, summary.pass, summary.skip, summary.failed))
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
os.exit(summary.failed == 0 and 0 or 1)
