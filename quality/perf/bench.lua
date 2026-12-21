-- Independent micro-benchmark lab: PUC Lua 5.4 vs LuaNC (-O0/-O1/-O2) vs
-- LuaJIT when installed. Runs in CI (quality.yml, deep profile); it compiles
-- LuaNC executables and therefore must not run on the developer host.
--
-- Every engine runs the SAME source and its printed checksum must match the
-- PUC result: a fast engine that computes something else is reported as
-- MISMATCH and its timings are discarded, never averaged.
--
-- usage: lua5.4 quality/perf/bench.lua [--samples=N] [--json=PATH] [--md=PATH] [--keep]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { samples = 7, keep = false }
for _, a in ipairs(arg or {}) do
  local n = a:match("^%-%-samples=(%d+)$")
  if n then opts.samples = tonumber(n)
  elseif a == "--keep" then opts.keep = true
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/perf.json")
opts.md = opts.md or (lab.quality .. "/reports/perf.md")

local work = lab.workdir("perf")
lab.scratch = work
lab.mkdirp(work .. "/build")
local warmup = 2

local programs = {
  { name = "startup", source = "print(0)\n" },
  { name = "fib", source = [[
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
print(fib(24))
]] },
  { name = "tables", source = [[
local sum = 0
for i = 1, 200000 do
  local t = { i, i + 1, i + 2 }
  sum = sum + t[1] + t[3]
end
print(sum)
]] },
  { name = "strings", source = [[
local parts = {}
for i = 1, 20000 do parts[#parts + 1] = tostring(i) end
local s = table.concat(parts, ",")
print(#s)
]] },
  { name = "patterns", source = [[
local s = string.rep("abc123def456 ", 2000)
local n = 0
for w in s:gmatch("%a+") do n = n + #w end
print(n)
]] },
  { name = "gc", source = [[
local x = {}
for i = 1, 100000 do x[i] = { i } end
collectgarbage()
collectgarbage()
print(#x)
]] },
}

-- Wall time of `cmd` in milliseconds, plus its captured stdout.
local function timed(cmd, dir)
  lab.mkdirp(dir)
  local script = dir .. "/timed.sh"
  lab.writefile(script, table.concat({
    "#!/bin/sh",
    "t0=$(date +%s%N)",
    cmd .. " > " .. lab.shquote(dir .. "/out.txt") .. " 2> " .. lab.shquote(dir .. "/err.txt"),
    "rc=$?",
    "t1=$(date +%s%N)",
    'echo "ms=$(( (t1-t0)/1000000 ))"',
    'echo "rc=$rc"',
  }, "\n") .. "\n")
  local rc, out = lab.exec("sh " .. lab.shquote(script), { cwd = dir })
  local ms = tonumber(out:match("ms=(%d+)") or "")
  local code = tonumber(out:match("rc=(%d+)") or "") or rc
  return code, ms, lab.readfile(dir .. "/out.txt") or ""
end

local function median(values)
  local v = {}
  for i, x in ipairs(values) do v[i] = x end
  table.sort(v)
  local n = #v
  if n == 0 then return nil end
  if n % 2 == 1 then return v[(n + 1) // 2] end
  return (v[n // 2] + v[n // 2 + 1]) / 2
end

local function stats(samples)
  local lo, hi = samples[1], samples[1]
  for _, s in ipairs(samples) do lo = math.min(lo, s); hi = math.max(hi, s) end
  return { median = median(samples), min = lo, max = hi, n = #samples }
end

local function host_info()
  local info = {}
  local function first(cmd, pattern)
    local rc, out = lab.exec(cmd)
    if rc ~= 0 then return nil end
    local value = pattern and out:match(pattern) or out
    return value and (value:gsub("%s+$", "")) or nil
  end
  info.cpu = first("grep -m1 'model name' /proc/cpuinfo", "model name%s*:%s*(.+)") or "unknown"
  info.cores = first("nproc") or "?"
  info.os = first("uname -srmo") or "unknown"
  info.lua = first(lab.reference .. " -v 2>&1", "Lua [%d%.]+") or "?"
  info.luajit = first("luajit -v 2>&1", "LuaJIT [%d%.]+") or "absent"
  info.gcc = first("gcc --version 2>/dev/null | head -1") or "absent"
  info.clang = first("clang --version 2>/dev/null | head -1") or "absent"
  return info
end

local function has(tool)
  return lab.exec("which " .. tool) == 0
end

local engines = { { name = "puc", cmd = lab.reference .. " " } }
if has("luajit") then engines[#engines + 1] = { name = "luajit", cmd = "luajit " } end

local results = {}
for _, prog in ipairs(programs) do
  local file = work .. "/" .. prog.name .. ".lua"
  lab.writefile(file, prog.source)
  local ref_rc, _, ref_out = timed(lab.shquote(lab.reference) .. " " .. lab.shquote(file), work .. "/" .. prog.name .. "-puc")
  local reference = { rc = ref_rc, out = ref_out }
  for _, engine in ipairs(engines) do
    local cmd
    if engine.name == "puc" then
      cmd = lab.shquote(lab.reference) .. " " .. lab.shquote(file)
    else
      cmd = engine.cmd .. lab.shquote(file)
    end
    local samples = {}
    local last_out, last_rc
    for i = 1, warmup + opts.samples do
      local rc, ms, out = timed(cmd, string.format("%s/%s-%s", work, prog.name, engine.name))
      last_rc, last_out = rc, out
      if i > warmup and ms then samples[#samples + 1] = ms end
    end
    local valid = last_rc == reference.rc and last_out == reference.out
    results[#results + 1] = {
      program = prog.name, engine = engine.name, level = "-",
      valid = valid, ms = valid and stats(samples) or nil,
      output = last_out:sub(1, 80),
    }
    print(string.format("%-9s %-6s %s", prog.name, engine.name,
      valid and string.format("median=%dms min=%d max=%d", results[#results].ms.median,
        results[#results].ms.min, results[#results].ms.max) or "MISMATCH"))
  end
  for _, level in ipairs({ 0, 1, 2 }) do
    local t0 = os.time()
    local exe, err = lab.compile(file, { level = level, outdir = work .. "/build" })
    local compile_ms = (os.time() - t0) * 1000
    if not exe then
      results[#results + 1] = { program = prog.name, engine = "luanc", level = level,
        valid = false, detail = (err or ""):sub(1, 200) }
      print(string.format("%-9s luanc O%d COMPILE_ERROR", prog.name, level))
    else
      local _, stat_out = lab.exec("stat -c %s " .. lab.shquote(exe))
      local size = tonumber((stat_out or ""):match("%d+") or "")
      local samples = {}
      local last_out, last_rc
      for i = 1, warmup + opts.samples do
        local rc, ms, out = timed(lab.shquote(exe), string.format("%s/%s-luanc-O%d", work, prog.name, level))
        last_rc, last_out = rc, out
        if i > warmup and ms then samples[#samples + 1] = ms end
      end
      local valid = last_rc == reference.rc and last_out == reference.out
      results[#results + 1] = {
        program = prog.name, engine = "luanc", level = level,
        valid = valid, ms = valid and stats(samples) or nil,
        compile_ms = compile_ms, exe_bytes = size, output = last_out:sub(1, 80),
      }
      print(string.format("%-9s luanc O%d %s compile=%dms size=%s", prog.name, level,
        valid and string.format("median=%dms min=%d max=%d", results[#results].ms.median,
          results[#results].ms.min, results[#results].ms.max) or "MISMATCH",
        compile_ms, tostring(size)))
    end
  end
end

local host = host_info()
lab.writefile(opts.json, json.encode({
  pin = lab.pins(), host = host, samples = opts.samples, warmup = warmup, results = results,
}) .. "\n")

local md = { "# Reproducible performance bench", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Host: %s, %s cores, %s", host.cpu, host.cores, host.os),
  string.format("- Engines: %s; LuaJIT: %s; gcc: %s; clang: %s",
    (function()
      local names = {}
      for _, e in ipairs(engines) do names[#names + 1] = e.name end
      names[#names + 1] = "luanc O0/O1/O2"
      return table.concat(names, ", ")
    end)(), host.luajit, host.gcc, host.clang),
  string.format("- %d samples after %d warm-ups; median, min and max in ms; a MISMATCH is excluded, never averaged",
    opts.samples, warmup), "",
  "| Program | Engine | Level | Median | Min | Max | Compile | Size | Valid |",
  "| --- | --- | --- | --- | --- | --- | --- | --- | --- |" }
for _, r in ipairs(results) do
  md[#md + 1] = string.format("| %s | %s | %s | %s | %s | %s | %s | %s | %s |", r.program, r.engine,
    tostring(r.level), r.ms and tostring(r.ms.median) or "-", r.ms and tostring(r.ms.min) or "-",
    r.ms and tostring(r.ms.max) or "-", r.compile_ms and tostring(r.compile_ms) or "-",
    r.exe_bytes and tostring(r.exe_bytes) or "-", tostring(r.valid))
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print("\nreport: " .. opts.json)
if opts.keep then print("work directory kept: " .. work) else os.execute("rm -rf " .. lab.shquote(work)) end
