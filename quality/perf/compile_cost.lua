-- Compile-cost probe: wall time, peak RSS and artifact size of the LuaNC CLI
-- on a fixed workload, per level and mode. It uses GNU time around the CLI
-- (quality/harness/lab.lua, opts.measure), so it is independent of the
-- compiler's own profiling instrumentation.
--
-- usage: lua5.4 quality/perf/compile_cost.lua [--samples=N] [--label=NAME]
--          [--json=PATH] [--md=PATH] [--extended-configs=all|first]
--
-- Workload: every file of quality/corpus/valid (the lab's corpus, identical at
-- every pin), compiled at -O0/-O1/-O2 strict and -O1 dynamic.
--
-- Conditions (measured separately, never compared across conditions):
--   cold         a fresh, empty object cache for every sample: nothing is
--                reused (the runtime objects are rebuilt each time).
--   warm         the cache is primed once with the same file, then the samples
--                reuse it (the runtime and module objects are hits).
--   no_cache     `--no-cache`: the CLI reuses nothing, cache directory aside.
--                Skipped (not faked) on revisions whose CLI lacks the flag.
--   incremental  the cache is primed on the original file, then a copy with one
--                changed line is compiled: the module object misses and the
--                runtime objects hit (a rebuild after a source change).
--
-- Additionally the owner's claim is measured on 01_values.lua
-- (compiler/tests/differential/01_values.lua of the pinned tree) in cold,
-- warm and no-cache, with the same instrument.
--
-- The probe runs in GitHub Actions only (the lab never compiles on the
-- developer host). It wipes only its own cache directory under the lab
-- workdir between samples.

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { samples = 3, label = "A", extended_configs = "all" }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-samples=(%d+)$") then opts.samples = tonumber(a:match("=(%d+)$"))
  elseif a:match("^%-%-label=") then opts.label = a:sub(9)
  elseif a:match("^%-%-extended%-configs=") then opts.extended_configs = a:sub(21)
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

local work = lab.workdir("compile-cost")
local cache_root = work .. "/cache"
local luanc_root = os.getenv("LUANC_ROOT") or "."

-- A revision only has the conditions its CLI implements: --no-cache appears
-- at G11, so at older revisions the condition is skipped, not faked.
local function cli_has(flag)
  local f = io.open(luanc_root .. "/compiler/src/luanc/cli.lua", "r")
  if not f then return false end
  local text = f:read("a")
  f:close()
  return text:find(flag, 1, true) ~= nil
end
local has_no_cache = cli_has("--no-cache")

local function cache_files(dir)
  local pipe = io.popen("find " .. lab.shquote(dir) .. " -type f 2>/dev/null | wc -l")
  local n = pipe and tonumber((pipe:read("a") or ""):match("%d+")) or 0
  if pipe then pipe:close() end
  return n
end

local function reset_dir(path)
  -- Only ever a path this probe built under the lab workdir (CI scratch).
  lab.mkdirp(path)
  os.execute("rm -rf " .. lab.shquote(path))
  lab.mkdirp(path)
end

-- One measured compile; returns measure {seconds, rss_kb} and artifact bytes.
local function measure(file, cfg, outdir, cache_dir, extra)
  local env = "LUANC_CACHE=" .. lab.shquote(cache_dir)
  local exe, err, measure = lab.compile(file, {
    level = cfg.level, mode = cfg.mode, outdir = outdir, measure = true,
    env = env, extra = extra,
  })
  if not exe then error(("%s O%d %s: %s"):format(file, cfg.level, cfg.mode, err or "?")) end
  if not measure then error("no measurement for " .. file) end
  local _, stat_out = lab.exec("stat -c %s " .. lab.shquote(exe))
  measure.exe_bytes = tonumber((stat_out or ""):match("%d+") or "0")
  return measure
end

-- Changed copy of a corpus file: one line appended, so the module content
-- differs while the chunk name still identifies the program.
local inc_dir = work .. "/incremental-src"
lab.mkdirp(inc_dir)
local function changed_copy(file)
  local src = assert(io.open(file, "rb"))
  local text = src:read("a")
  src:close()
  local copy = inc_dir .. "/" .. (file:match("([^/\\]+)$") or "prog.lua")
  local out = assert(io.open(copy, "wb"))
  out:write(text, "\n-- incremental probe: one changed line\n")
  out:close()
  return copy
end

-- samples of one file under one condition; returns the measures and the
-- cache content before the measured samples (0 = nothing could be reused,
-- so the condition is not warm whatever the timings say).
local function sample_file(file, cfg, condition, index)
  local tag = ("%s/%s/O%d-%s/%d"):format(condition, opts.label, cfg.level, cfg.mode, index)
  local cache = cache_root .. "/" .. tag
  local outdir = work .. "/out/" .. tag
  local measures = {}
  local primed = 0
  local extra = (condition == "no_cache") and "--no-cache" or nil
  if condition == "cold" then
    for s = 1, opts.samples do
      local d = cache .. "/s" .. s
      reset_dir(d)
      measures[#measures + 1] = measure(file, cfg, outdir, d, extra)
    end
  elseif condition == "warm" then
    reset_dir(cache)
    measure(file, cfg, outdir, cache)  -- prime, not measured
    primed = cache_files(cache)
    for _ = 1, opts.samples do measures[#measures + 1] = measure(file, cfg, outdir, cache) end
  elseif condition == "no_cache" then
    reset_dir(cache)
    for _ = 1, opts.samples do measures[#measures + 1] = measure(file, cfg, outdir, cache, extra) end
  elseif condition == "incremental" then
    reset_dir(cache)
    measure(file, cfg, outdir, cache)  -- prime the runtime objects
    primed = cache_files(cache)
    local copy = changed_copy(file)
    for _ = 1, opts.samples do measures[#measures + 1] = measure(copy, cfg, outdir, cache) end
  else
    error("unknown condition " .. condition)
  end
  return measures, primed
end

local function aggregate(list)
  local secs, rss, sizes = {}, {}, {}
  for _, m in ipairs(list) do
    secs[#secs + 1] = m.seconds
    rss[#rss + 1] = m.rss_kb
    sizes[#sizes + 1] = m.exe_bytes
  end
  return { seconds = stats(secs), rss_kb = stats(rss), exe_bytes = stats(sizes) }
end

-- The full workload for one condition and config, with the per-file medians.
local function workload(condition, cfg)
  local all = {}
  local per_file = {}
  local primed_min = math.huge
  for _, file in ipairs(files) do
    local ms, primed = sample_file(file, cfg, condition, 1)
    for _, m in ipairs(ms) do all[#all + 1] = m end
    local agg = aggregate(ms)
    per_file[#per_file + 1] = { file = file:match("([^/]+)$"), seconds = agg.seconds }
    if primed < primed_min then primed_min = primed end
  end
  local agg = aggregate(all)
  local total = 0
  for _, f in ipairs(per_file) do total = total + f.seconds.median end
  return {
    condition = condition, level = cfg.level, mode = cfg.mode,
    seconds = agg.seconds, rss_kb = agg.rss_kb, exe_bytes = agg.exe_bytes,
    -- least cache content before the measured samples: 0 = nothing reused
    cache_files_before_samples_min = (primed_min == math.huge) and 0 or primed_min,
    total_median_seconds = total, per_file = per_file,
  }
end

local results = {}
for ci, cfg in ipairs(configs) do
  local conditions = { "cold" }
  if opts.extended_configs == "all" or ci == 2 then
    conditions = { "cold", "warm", "incremental" }
    if has_no_cache then table.insert(conditions, 3, "no_cache") end
  end
  for _, condition in ipairs(conditions) do
    io.stderr:write(("probe %s %s O%d %s\n"):format(opts.label, condition, cfg.level, cfg.mode))
    results[#results + 1] = workload(condition, cfg)
  end
end

-- The owner's claim, on the pinned tree's own file.
local owner = nil
local claim_file = (os.getenv("LUANC_ROOT") or "") .. "/compiler/tests/differential/01_values.lua"
local claim_probe = io.open(claim_file, "r")
if claim_probe then
  claim_probe:close()
  local cfg = { level = 1, mode = "strict" }
  owner = { file = "01_values.lua" }
  local claim_conditions = { "cold", "warm" }
  if has_no_cache then claim_conditions[#claim_conditions + 1] = "no_cache" end
  for _, condition in ipairs(claim_conditions) do
    local ms, primed = sample_file(claim_file, cfg, condition, 2)
    local agg = aggregate(ms)
    agg.cache_files_before_samples = primed
    owner[condition] = agg
  end
else
  owner = { file = "01_values.lua", status = "SKIP: not in the pinned tree" }
end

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

local revision = "unknown"
local rf = io.open((os.getenv("LUANC_ROOT") or "") .. "/.quality-ref", "r")
if rf then revision = (rf:read("a") or ""):gsub("%s+$", ""); rf:close() end

lab.writefile(opts.json, json.encode({
  pin = lab.pins(), label = opts.label, luanc = revision,
  host = { cpu = host_cpu, cores = host_cores },
  samples = opts.samples, files = #files, results = results, owner_claim = owner,
}) .. "\n")

local md = {
  "# Compile-cost probe (independent)",
  "",
  string.format("- Pins: product `%s`; LuaNC `%s` (%s); %d corpus files, %d samples each",
    lab.pins().product:sub(1, 7), revision:sub(1, 7), opts.label, #files, opts.samples),
  string.format("- Host: %s, %d cores", host_cpu, host_cores),
  "- Instrument: GNU time around the LuaNC CLI (wall seconds and peak RSS of",
  "  the CLI plus the C compiler it spawns); medians over all samples.",
  "  Conditions are measured separately: cold (fresh cache per sample), warm",
  "  (primed cache), no_cache (`--no-cache`), incremental (primed cache, one",
  "  changed line). Never compare a warm number against a cold one.",
  "",
  "| Condition | Mode | Level | Median s | Min s | Max s | Median RSS MB | Median size KB | Workload s | Cache files |",
  "| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |",
}
for _, r in ipairs(results) do
  md[#md + 1] = string.format("| %s | %s | O%d | %.2f | %.2f | %.2f | %.1f | %.1f | %.1f | %d |",
    r.condition, r.mode, r.level, r.seconds.median, r.seconds.min, r.seconds.max,
    r.rss_kb.median / 1024, r.exe_bytes.median / 1024, r.total_median_seconds,
    r.cache_files_before_samples_min)
end
md[#md + 1] = ""
if owner.status then
  md[#md + 1] = "- `01_values.lua` scenario: " .. owner.status
else
  local parts = {}
  for _, condition in ipairs({ "cold", "warm", "no_cache" }) do
    if owner[condition] then
      parts[#parts + 1] = string.format("%s %.0f ms (cache files %d)", condition,
        owner[condition].seconds.median * 1000, owner[condition].cache_files_before_samples)
    end
  end
  -- These are the lab's numbers for the scenario the owner measured; the
  -- owner's own figures are cited in the report, never mixed in here.
  md[#md + 1] = "- `01_values.lua` scenario (O1 strict, medians, measured by the lab): " .. table.concat(parts, ", ")
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print(table.concat(md, "\n"))
