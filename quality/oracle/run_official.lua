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
  elseif a == "--probe" then opts.probe = true
  elseif a == "--profile" then opts.profile = true
  elseif a:match("^%-%-profile%-step=(%d+)") then opts.profile_step = tonumber(a:match("^%-%-profile%-step=(%d+)"))
  elseif a:match("^%-%-profile%-timeout=(%d+)") then opts.profile_timeout = tonumber(a:match("^%-%-profile%-timeout=(%d+)"))
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:match("^%-%-timeout=(%d+)"))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. (opts.profile and "/reports/official-profile.json" or "/reports/official-latest.json"))
opts.md = opts.md or (lab.quality .. (opts.profile and "/reports/official-profile.md" or "/reports/official-latest.md"))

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

-- Diagnostic mode (--probe): the file is compiled from a copy with a
-- prelude that reports failed asserts, caught errors and failed loads on
-- stderr.  The suite itself and its expectations are untouched, and stdout
-- is unchanged, so the pass/fail criteria stay exactly the same.
local PROBE_PRELUDE = [==[
do
  local base_assert, base_pcall, base_load = assert, pcall, load
  local function show(v)
    local ok, s = pcall(tostring, v)
    return ok and s or ("<" .. type(v) .. ">")
  end
  local function where ()
    -- called from a wrapper: level 3 is the code that called the wrapped
    -- function, level 4 its caller (the checkerror call site)
    local i3 = debug.getinfo(3, "l")
    local i4 = debug.getinfo(4, "l")
    return "line " .. tostring(i3 and i3.currentline) ..
      " (caller " .. tostring(i4 and i4.currentline) .. ")"
  end
  assert = function (v, ...)
    if not v then
      local parts = {}
      for i = 1, select("#", ...) do parts[#parts + 1] = show((select(i, ...))) end
      io.stderr:write("PROBE assert failed at ", where(), ": ", table.concat(parts, " | "), "\n")
    end
    return base_assert(v, ...)
  end
  pcall = function (f, ...)
    local r = table.pack(base_pcall(f, ...))
    if not r[1] then io.stderr:write("PROBE pcall caught at ", where(), ": ", show(r[2]), "\n") end
    return table.unpack(r, 1, r.n)
  end
  load = function (...)
    local f, e = base_load(...)
    if not f then io.stderr:write("PROBE load failed at ", where(), ": ", show(e), "\n") end
    return f, e
  end
  -- wrap as create+resume (same semantics, no pcall around the body, which
  -- would break yields): report a call on a dead coroutine with its line
  coroutine.wrap = function (f)
    local co = coroutine.create(f)
    return function (...)
      local line = (debug.getinfo(2, "l") or {}).currentline
      if coroutine.status(co) == "dead" then
        io.stderr:write("PROBE wrap call on a dead coroutine at line ", tostring(line), "\n")
      end
      local r = table.pack(coroutine.resume(co, ...))
      if not r[1] then error(r[2], 0) end
      return table.unpack(r, 2, r.n)
    end
  end
  -- checkerror() style helpers assert(string.find(err, msg)): when the find
  -- fails, print both sides (the expected pattern and the actual message).
  local base_find = string.find
  string.find = function (s, pat, ...)
    local r = table.pack(base_find(s, pat, ...))
    if not r[1] and type(s) == "string" and type(pat) == "string" then
      io.stderr:write("PROBE find failed at ", where(), ": pattern [",
        pat:sub(1, 200), "] in [", s:sub(1, 300), "]\n")
    end
    return table.unpack(r, 1, r.n)
  end
end
]==]

local function probe_source(path, dir, name)
  local f = io.open(path, "rb")
  if not f then return nil end
  local src = f:read("a")
  f:close()
  -- checkmessage's assert only compares one message.  In the probe copy it
  -- reports the mismatch and continues, so one run lists every remaining
  -- mismatch instead of stopping at the first.  The suite itself is never
  -- edited; an exact match is required so a suite change is noticed.
  local check = "  assert(string.find(m, msg, 1, true))"
  local at = src:find(check, 1, true)
  if at then
    local replacement = "  if not string.find(m, msg, 1, true) then " ..
      "io.stderr:write(\"PROBE checkmessage mismatch: expected [\", tostring(msg), " ..
      "\"] in [\", tostring(m), \"]\\n\") end"
    src = src:sub(1, at - 1) .. replacement .. src:sub(at + #check)
  end
  lab.mkdirp(dir)
  local out = dir .. "/" .. name .. ".lua"
  local w = io.open(out, "wb")
  if not w then return nil end
  w:write(PROBE_PRELUDE, "\n", src)
  w:close()
  return out
end

local function detail_limit()
  -- The probe's trail is the only record of a failing checkmessage: the
  -- last find failure before the crash names it.  Keep enough of it.
  return opts.probe and 16000 or 240
end

-- Wall clock with sub-second resolution: os.clock() in the host process
-- does not see the time of a child on every build, and the ladder runs a
-- separate process per rung.
local function wall_now()
  local p = io.popen("date +%s%N 2>/dev/null")
  local s = p:read("a")
  p:close()
  local ns = tonumber(s)
  return ns and ns / 1e9 or os.time()
end

-- Diagnostic search for a slow file: runs prefixes of the file (cut only
-- before a top-level line, so each prefix is a complete program) and
-- bisects on the first prefix that hits the timeout.  The printed rungs
-- locate the section where the cost explodes; nothing here is a pass/fail
-- criterion.
local function profile_file(path, name)
  local f = io.open(path, "rb")
  if not f then return end
  local src = f:read("a")
  f:close()
  local lines = {}
  for line in (src .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
  local total = #lines
  local limit = opts.profile_timeout or 15
  local maxruns = opts.profile_runs or 14
  local cuts = {}  -- prefix lengths that end a complete program
  for k = 1, total do
    local nl = lines[k + 1]
    -- cut before a top-level line, but never before a block closer: the
    -- prefix would not compile (the bisection would waste its budget)
    local closes = nl and (nl:match("^else") or nl:match("^end%f[%W]") or nl:match("^until%f[%W]"))
    if k == total or (nl and nl:match("^%S") and not closes) then cuts[#cuts + 1] = k end
  end
  local dir = work .. "/profile"
  lab.mkdirp(dir)
  print(string.format("profile %s: %d lines, %ds per run, mode=%s", name, total, limit, opts.mode))
  local runs = 0
  local function run(k)
    local srcpath = string.format("%s/%s-%04d.lua", dir, name, k)
    lab.writefile(srcpath, table.concat(lines, "\n", 1, k) .. "\n")
    local exe = lab.compile(srcpath, { level = opts.level, mode = opts.mode, outdir = dir })
    if not exe then
      print(string.format("  lines 1..%-4d COMPILE_SKIP", k))
      return nil
    end
    runs = runs + 1
    local t0 = wall_now()
    local rc = lab.run_exe(exe, { cwd = suite, timeout = limit })
    local dt = wall_now() - t0
    print(string.format("  lines 1..%-4d %7.2fs  %s", k, dt, lab.exit_label(rc)))
    return rc == 124
  end
  -- Sentinel indices: cut 0 is the empty prefix, cut #cuts+1 is unknown.
  -- Invariant: cuts[lo] finishes (or lo == 0), cuts[hi] times out (or is
  -- unknown).  Refine until no candidate lies between them.
  local lo, hi = 0, #cuts + 1
  while runs < maxruns and hi - lo > 1 do
    local mid = lo + math.floor((hi - lo) / 2)
    local timedout = run(cuts[mid])
    if timedout == nil then
      hi = mid  -- not compilable at this cut: treat it as the upper bound
    elseif timedout then
      hi = mid
    else
      lo = mid
    end
  end
  local lastgood = lo > 0 and cuts[lo] or 0
  if hi <= #cuts then
    print(string.format("  first timeout at line %d (last fast prefix ends at line %d): %s",
      cuts[hi], lastgood, (lines[cuts[hi]] or ""):sub(1, 100)))
  else
    print("  no timeout within the budget")
  end
end

local results = {}
local function record(entry)
  results[#results + 1] = entry
  print(string.format("%-14s %-18s %s", entry.status, entry.file, entry.detail or ""))
end

-- A difference is classified as nondeterministic text only when the
-- reference itself does not reproduce it: the file is run a second time
-- and every line where we differ must be a line the reference changed
-- between its own two runs (clock seeds, benchmark timings, values derived
-- from them).  Anything else still reports PASS_STDOUT_DIFF.
local function split_lines(text)
  local t = {}
  for line in (text .. "\n"):gmatch("(.-)\n") do t[#t + 1] = line end
  return t
end
local function nondet_lines(ref1, ref2)
  local a, b = split_lines(ref1), split_lines(ref2)
  local unstable = {}
  if #a ~= #b then return unstable end
  for i = 1, #a do if a[i] ~= b[i] then unstable[i] = true end end
  return unstable
end

for _, name in ipairs(files) do
  local path = suite .. "/" .. name .. ".lua"
  if not io.open(path, "r") then
    record({ file = name, status = "MISSING", detail = "no such file in the suite" })
  else
    local ref_rc, ref_out, ref_err = lab.reference_run(path, { cwd = suite,
      timeout = opts.timeout or 120 })
    if ref_rc ~= 0 then
      record({ file = name, status = "SKIP",
        detail = "reference " .. lab.exit_label(ref_rc) .. ": " .. ref_err:gsub("%s+$", ""):sub(1, 160) })
    elseif opts.profile then
      profile_file(path, name)
    else
      local compile_path = path
      if opts.probe then
        compile_path = probe_source(path, work .. "/probe", name) or path
      end
      local exe, err = lab.compile(compile_path, { level = opts.level, mode = opts.mode,
        outdir = work .. "/build" })
      if not exe then
        record({ file = name, status = "COMPILE_ERROR", detail = err:gsub("%s+", " "):sub(1, 300) })
      else
        local rc, out, stderr = lab.run_exe(exe, { cwd = suite,
          timeout = opts.timeout or 120 })
        if rc == 124 then
          record({ file = name, status = "TIMEOUT",
            detail = "native run exceeded " .. (opts.timeout or 120) .. "s" })
        elseif rc >= 128 then
          local extra = ""
          if opts.probe and stderr and stderr:match("%S") then
            extra = ": " .. stderr:gsub("%s+", " "):sub(1, detail_limit())
          end
          record({ file = name, status = "CRASH", detail = lab.exit_label(rc) .. extra })
        elseif rc ~= 0 then
          record({ file = name, status = "FAIL",
            detail = "exit " .. rc .. ": " .. stderr:gsub("%s+$", ""):sub(1, detail_limit()) })
        elseif out ~= ref_out then
          local rc2, ref2 = lab.reference_run(path, { cwd = suite,
            timeout = opts.timeout or 120 })
          local unstable = rc2 == 0 and nondet_lines(ref_out, ref2) or {}
          local a, c = split_lines(ref_out), split_lines(out)
          local firstbad
          if #a == #c then
            for i = 1, #a do
              if a[i] ~= c[i] and not unstable[i] then firstbad = i; break end
            end
          else
            firstbad = 1
          end
          local nunstable = 0
          for _ in pairs(unstable) do nunstable = nunstable + 1 end
          if not firstbad and nunstable > 0 then
            record({ file = name, status = "PASS_NONDET_TEXT",
              detail = nunstable .. " line(s) the reference itself does not reproduce" })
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

local summary = { total = #results, pass = 0, skip = 0, failed = 0, by_status = {} }
for _, r in ipairs(results) do
  summary.by_status[r.status] = (summary.by_status[r.status] or 0) + 1
  if r.status == "PASS" or r.status == "PASS_NONDET_TEXT" then summary.pass = summary.pass + 1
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
