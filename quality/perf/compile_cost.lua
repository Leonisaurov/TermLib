-- Compile-cost probe: wall time, peak RSS and artifact size of the LuaNC CLI
-- on a fixed workload, per level and mode. It uses GNU time around the CLI
-- (quality/harness/lab.lua, opts.measure), so it is independent of the
-- compiler's own profiling instrumentation.
--
-- usage: lua5.4 quality/perf/compile_cost.lua [--samples=N] [--json=PATH] [--md=PATH]
--
-- Workload: every file of quality/corpus/valid (the lab's corpus, identical at
-- every pin), compiled at -O0/-O1/-O2 strict and -O1 dynamic. Reported per
-- level/mode: median, min and max of the compile seconds and of the peak RSS,
-- the median artifact size and the sum of the per-file medians (the whole
-- workload cost).

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { samples = 3 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-samples=(%d+)$") then opts.samples = tonumber(a:match("=(%d+)$"))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/compile-cost.json")
opts.md = opts.md or (lab.quality .. "/reports/compile-cost.md")

local dir = lab.quality .. "/corpus/valid"
local files = {}
local pipe = io.popen("ls " .. lab.shquote(dir) .. " 2>/dev/null")
for name in (pipe and pipe:read("a") or ""):gmatch("[^\n]+") do
  if name:match("%.lua$") then files[#files + 1] = dir .. "/" .. name end
end
if pipe then pipe:close() end
table.sort(files)
assert(#files > 0, "no corpus files under " .. dir)

local function stats(values)
  table.sort(values)
  local n = #values
  return {
    n = n,
    min = values[1],
    max = values[n],
    median = (n % 2 == 1) and values[(n + 1) // 2]
      or (values[n // 2] + values[n // 2 + 1]) / 2,
  }
end

local configs = {
  { level = 0, mode = "strict" },
  { level = 1, mode = "strict" },
  { level = 2, mode = "strict" },
  { level = 1, mode = "dynamic" },
}

local outdir = lab.workdir("compile-cost")
local results = {}
for _, cfg in ipairs(configs) do
  local secs, rss, sizes, per_file = {}, {}, {}, {}
  for _, file in ipairs(files) do
    local file_secs = {}
    for _ = 1, opts.samples do
      local exe, err, measure = lab.compile(file, {
        level = cfg.level, mode = cfg.mode, outdir = outdir, measure = true,
      })
      if not exe then error(("%s O%d %s: %s"):format(file, cfg.level, cfg.mode, err or "?")) end
      if not measure then error("no measurement for " .. file) end
      secs[#secs + 1] = measure.seconds
      rss[#rss + 1] = measure.rss_kb
      file_secs[#file_secs + 1] = measure.seconds
      local _, stat_out = lab.exec("stat -c %s " .. lab.shquote(exe))
      sizes[#sizes + 1] = tonumber((stat_out or ""):match("%d+") or "0")
    end
    per_file[#per_file + 1] = {
      file = file:match("([^/]+)$"),
      seconds = stats(file_secs),
    }
  end
  local total = 0
  for _, f in ipairs(per_file) do total = total + f.seconds.median end
  results[#results + 1] = {
    level = cfg.level, mode = cfg.mode,
    seconds = stats(secs), rss_kb = stats(rss), exe_bytes = stats(sizes),
    total_median_seconds = total,
    per_file = per_file,
  }
end

lab.writefile(opts.json, json.encode({
  pin = lab.pins(), host = { cpu = host_cpu, cores = host_cores },
  samples = opts.samples, files = #files, results = results,
}) .. "\n")

local function cpu_model()
  local f = io.open("/proc/cpuinfo")
  if not f then return "unknown CPU" end
  for line in f:lines() do
    local m = line:match("^model name%s*:%s*(.+)$")
    if m then f:close(); return m end
  end
  f:close()
  return "unknown CPU"
end
local function cpu_count()
  local f = io.open("/proc/cpuinfo")
  if not f then return 0 end
  local n = 0
  for line in f:lines() do if line:match("^processor%s*:") then n = n + 1 end end
  f:close()
  return n
end
local host_cpu = cpu_model()
local host_cores = cpu_count()

local md = {
  "# Compile-cost probe (independent)",
  "",
  string.format("- Pins: product `%s`, LuaNC `%s`; %d corpus files, %d samples each",
    lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7), #files, opts.samples),
  string.format("- Host: %s, %d cores", host_cpu, host_cores),
  "- Instrument: GNU time around the LuaNC CLI (wall seconds and peak RSS of",
  "  the CLI plus the C compiler it spawns); medians over all samples.",
  "",
  "| Mode | Level | Median s | Min s | Max s | Median RSS MB | Median size KB | Workload s |",
  "| --- | --- | --- | --- | --- | --- | --- | --- |",
}
for _, r in ipairs(results) do
  md[#md + 1] = string.format("| %s | O%d | %.2f | %.2f | %.2f | %.1f | %.1f | %.1f |",
    r.mode, r.level, r.seconds.median, r.seconds.min, r.seconds.max,
    r.rss_kb.median / 1024, r.exe_bytes.median / 1024, r.total_median_seconds)
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print(table.concat(md, "\n"))
