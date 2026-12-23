-- Integrated cache probe on the shipped product tree: the build tool's own
-- cost and the compiler's object cache, measured separately.
--
-- usage: lua5.4 quality/perf/build_cache.lua [--targets=termlib,hello,studio]
--          [--samples=N] [--product=PATH] [--json=PATH] [--md=PATH]
--
-- Needs: PRODUCT_ROOT (or --product) materialized, lua5.4, cc.
-- Runs in GitHub Actions only: it builds the product.
--
-- Targets (kind decides what is measured):
--   termlib  kind "tool": `bin/luamake build termlib` with no native step -
--            the build tool itself (project load, dependency graph, bundle).
--   hello    kind "compile": the product's LuaNC compiling examples/hello.lua
--            in Native Dynamic (`luanc compile --aot=dynamic`, two roots).
--   studio   kind "compile": the same for studio/main.lua. Studio's TUI cannot
--            be executed here, so only the compiler path is measured. Dynamic
--            is the mode the apps run in; strict AOT cannot resolve the
--            product's dynamic require(...) without a manifest.
--
-- Why this shape: the measured `termlib` target is pure Lua (no native
-- step), so LuaMake's own object cache had no C object to cache for it; the
-- object cache G14 uses as its incremental lever is LuaNC's
-- (docs/G14_STATE.md:36). G14 does build and link native targets elsewhere,
-- so the tool and compiler measurements are reported separately, never
-- mixed.
--
-- Conditions, measured separately (never compared across):
--   cold        wiped build dir, fresh LuaNC cache: the first compilation.
--   warm        the same dirs, no change: the cache can hit.
--   incremental the same dirs after one changed line in the entry module.
--   no_cache    wiped build dir, fresh cache, `--no-cache` (compile) or
--               `--no-objcache` (tool): the caches are disabled.
--
-- C compiler invocations are counted with a PATH shim (the real compiler is
-- exec'd by absolute path after logging).

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { samples = 2, targets = "termlib,hello,studio", timeout = 900 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-samples=(%d+)$") then opts.samples = tonumber(a:match("=(%d+)$"))
  elseif a:match("^%-%-targets=") then opts.targets = a:sub(11)
  elseif a:match("^%-%-timeout=(%d+)$") then opts.timeout = tonumber(a:match("=(%d+)$"))
  elseif a:match("^%-%-product=") then opts.product = a:sub(11)
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.product = opts.product or os.getenv("PRODUCT_ROOT")
assert(opts.product, "PRODUCT_ROOT or --product is required")
opts.json = opts.json or (lab.quality .. "/reports/build-cache.json")
opts.md = opts.md or (lab.quality .. "/reports/build-cache.md")

local targets = {}
for t in opts.targets:gmatch("[^,]+") do targets[#targets + 1] = t end

-- kind: "tool" builds with LuaMake only; "compile" measures the compiler.
-- entry: the module changed by the incremental condition.
local spec = {
  termlib = { kind = "tool", target = "termlib", entry = "src/termlib/init.lua" },
  hello = { kind = "compile", entry = "examples/hello.lua" },
  studio = { kind = "compile", entry = "studio/main.lua" },
}

local work = lab.workdir("build-cache")
local build = opts.product .. "/build"
local luanc = opts.product .. "/compiler/tools/luanc.lua"

-- PATH shim: log every C compiler invocation, then run the real compiler.
local shim = work .. "/shim"
lab.mkdirp(shim)
local function make_shim(name)
  local real = "/usr/bin/" .. name
  local f = io.open(real, "r")
  if not f then return end
  f:close()
  local script = [[
#!/bin/sh
printf '%s\n' "$*" >> "$CC_LOG"
exec REAL "$@"
]]
  lab.writefile(shim .. "/" .. name, (script:gsub("REAL", real)))
  os.execute("chmod +x " .. lab.shquote(shim .. "/" .. name))
end
for _, name in ipairs({ "cc", "gcc", "clang" }) do make_shim(name) end

local function stats(values)
  table.sort(values)
  local n = #values
  return {
    n = n, min = values[1], max = values[n],
    median = (n % 2 == 1) and values[(n + 1) // 2]
      or (values[n // 2] + values[n // 2 + 1]) / 2,
  }
end

local function count_lines(path)
  local n = 0
  for _ in io.lines(path) do n = n + 1 end
  return n
end

local function du_kb(path)
  local _, out = lab.exec("du -sk " .. lab.shquote(path))
  return tonumber((out or ""):match("%d+") or "0")
end

local function fresh(path)
  -- Only ever a path this probe built under the lab workdir (CI scratch).
  os.execute("rm -rf " .. lab.shquote(path))
  lab.mkdirp(path)
end

-- One build/compile; returns seconds, peak RSS, artifact KB and C invocations.
local function run_once(target, condition, luanc_cache, log)
  local s = spec[target] or {}
  local cmd
  if s.kind == "tool" then
    local extra = (condition == "no_cache") and "--no-objcache " or ""
    cmd = ("env PATH=%s:$PATH CC_LOG=%s LUANC_CACHE=%s /usr/bin/time -f '__LAB_MEASURE__ %%e %%M' %s bin/luamake %sbuild %s"):format(
      shim, lab.shquote(log), lab.shquote(luanc_cache), lab.host_lua, extra, s.target)
  else
    local out = work .. "/out/" .. target .. "-" .. condition
    lab.mkdirp(work .. "/out")
    local extra = (condition == "no_cache") and " --no-cache" or ""
    -- Two roots: the project root and src/ (the product's add_includedirs).
    -- Native Dynamic: the mode the apps run in; strict AOT cannot resolve the
    -- product's dynamic require(...) without a manifest.
    cmd = ("env PATH=%s:$PATH CC_LOG=%s LUANC_CACHE=%s /usr/bin/time -f '__LAB_MEASURE__ %%e %%M' lua5.4 %s compile %s --root %s --root %s -O1 --aot=dynamic -o %s%s"):format(
      shim, lab.shquote(log), lab.shquote(luanc_cache), luanc,
      lab.shquote(opts.product .. "/" .. (s.entry or "")), lab.shquote(opts.product),
      lab.shquote(opts.product .. "/src"), lab.shquote(out), extra)
  end
  local rc, o, err = lab.exec(cmd, { cwd = opts.product, timeout = opts.timeout })
  local secs, rss = (err or ""):match("__LAB_MEASURE__ ([%d%.]+) (%d+)")
  if rc ~= 0 then
    error(("%s %s: exit %d\nstdout: %s\nstderr: %s"):format(
      target, condition, rc, (o or ""):gsub("%s+$", ""):sub(1, 800),
      (err or ""):gsub("%s+$", ""):sub(1, 800)))
  end
  local artifact
  if s.kind == "tool" then
    artifact = du_kb(build)
  else
    local _, sz = lab.exec("stat -c %s " .. lab.shquote(work .. "/out/" .. target .. "-" .. condition))
    artifact = math.floor((tonumber((sz or ""):match("%d+") or "0")) / 1024)
  end
  return {
    seconds = tonumber(secs) or 0,
    rss_kb = tonumber(rss) or 0,
    artifact_kb = artifact,
    c_invocations = count_lines(log),
  }
end

local results = {}
for _, target in ipairs(targets) do
  local s = spec[target] or {}
  local luanc_cache = work .. "/luanc-" .. target
  local log = work .. "/cc-" .. target .. ".log"
  local src = opts.product .. "/" .. (s.entry or "")
  local per = { cold = {}, warm = {}, incremental = {}, no_cache = {} }
  for sample = 1, opts.samples do
    io.stderr:write(("probe %s sample %d/%d\n"):format(target, sample, opts.samples))
    fresh(build); fresh(luanc_cache)
    lab.writefile(log, "")
    per.cold[#per.cold + 1] = run_once(target, "cold", luanc_cache, log)
    lab.writefile(log, "")
    per.warm[#per.warm + 1] = run_once(target, "warm", luanc_cache, log)
    local f = io.open(src, "a")
    if f then f:write(("\n-- build-cache probe %d\n"):format(sample)); f:close() end
    lab.writefile(log, "")
    per.incremental[#per.incremental + 1] = run_once(target, "incremental", luanc_cache, log)
    fresh(build); fresh(luanc_cache)
    lab.writefile(log, "")
    per.no_cache[#per.no_cache + 1] = run_once(target, "no_cache", luanc_cache, log)
  end
  local entry_out = { target = target, kind = s.kind, entry = s.entry }
  for _, condition in ipairs({ "cold", "warm", "incremental", "no_cache" }) do
    local secs, rss, size, cc = {}, {}, {}, {}
    for _, m in ipairs(per[condition]) do
      secs[#secs + 1] = m.seconds; rss[#rss + 1] = m.rss_kb
      size[#size + 1] = m.artifact_kb; cc[#cc + 1] = m.c_invocations
    end
    entry_out[condition] = {
      seconds = stats(secs), rss_kb = stats(rss),
      artifact_kb = stats(size), c_invocations = stats(cc),
    }
  end
  results[#results + 1] = entry_out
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

local product = "unknown"
local rf = io.open(opts.product .. "/.quality-ref", "r")
if rf then product = (rf:read("a") or ""):gsub("%s+$", ""); rf:close() end

lab.writefile(opts.json, json.encode({
  pin = lab.pins(), product = product, host = { cpu = cpu_model() },
  samples = opts.samples, targets = targets, results = results,
}) .. "\n")

local md = {
  "# Integrated cache probe (build tool and compiler on the product tree)",
  "",
  string.format("- Product `%s`; pin product `%s`; %d samples per condition",
    product:sub(1, 7), lab.pins().product:sub(1, 7), opts.samples),
  string.format("- Host: %s", cpu_model()),
  "- Instrument: GNU time around the command; C compiler invocations",
  "  counted by a logging shim. Conditions are separate: cold, warm,",
  "  incremental (one changed module), no_cache.",
  "- `termlib` is the build tool only (no native step); `hello` and `studio`",
  "  are the product's LuaNC compiling an entry (Studio's TUI is not run).",
  "",
  "| Target (kind) | Condition | Median s | Min s | Max s | RSS MB | Artifact KB | C invocations |",
  "| --- | --- | --- | --- | --- | --- | --- | --- |",
}
for _, r in ipairs(results) do
  for _, condition in ipairs({ "cold", "warm", "incremental", "no_cache" }) do
    local c = r[condition]
    md[#md + 1] = string.format("| %s (%s) | %s | %.2f | %.2f | %.2f | %.1f | %d | %d |",
      r.target, r.kind, condition, c.seconds.median, c.seconds.min, c.seconds.max,
      c.rss_kb.median / 1024, c.artifact_kb.median, c.c_invocations.median)
  end
end
lab.writefile(opts.md, table.concat(md, "\n") .. "\n")
print(table.concat(md, "\n"))
