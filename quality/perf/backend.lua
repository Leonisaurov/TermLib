-- Independent performance methodology for the direct-backend evaluation.
-- Compares PUC Lua 5.4, LuaJIT (when available), the previous G12.6 LuaNC
-- C backend (PREV_LUANC_ROOT), and the candidate direct backend (LUANC_ROOT).
-- Categories are kept separate, outputs are validated against PUC before a
-- timing is accepted, and medians/min/max are reported without arbitrary
-- acceptance thresholds.
-- usage: lua5.4 quality/perf/backend.lua [--samples=N] [--json=] [--md=]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { samples = 3 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-samples=(%d+)") then opts.samples = tonumber(a:sub(11))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/backend-perf.json")
opts.md = opts.md or (lab.quality .. "/reports/backend-perf.md")
local prev = os.getenv("PREV_LUANC_ROOT")
assert(prev and prev ~= "", "PREV_LUANC_ROOT is required")
local cand = lab.luanc
local work = lab.workdir("backend-perf")
lab.scratch = work
lab.mkdirp(work .. "/build")
lab.mkdirp(work .. "/src")
lab.mkdirp(work .. "/out")
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function q(s) return lab.shquote(s) end
local function median(v)
  table.sort(v); local n = #v
  if n == 0 then return nil end
  if n % 2 == 1 then return v[(n + 1) // 2] end
  return (v[n // 2] + v[n // 2 + 1]) / 2
end
local function stats(v)
  table.sort(v)
  return { n = #v, median = median(v), min = v[1], max = v[#v] }
end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function cmd_output(cmd) local _, out = lab.exec(cmd); return out or "" end

-- Timed command helper: returns rc, stdout, stderr, seconds, maxrss_kb.
local function timed(cmd, tag, opts2)
  opts2 = opts2 or {}
  local out = work .. "/out/" .. tag .. ".out"
  local err = work .. "/out/" .. tag .. ".err"
  local tf = work .. "/out/" .. tag .. ".time"
  local sf = work .. "/out/" .. tag .. ".sh"
  local script = table.concat({
    "#!/bin/sh",
    "/usr/bin/time -o " .. q(tf) .. " -f '%e %U %S %M' " .. (opts2.timeout and
      ("timeout -k 5 " .. opts2.timeout .. " ") or "") .. cmd ..
      " > " .. q(out) .. " 2> " .. q(err),
    "echo $? > " .. q(work .. "/out/" .. tag .. ".code"),
  }, "\n") .. "\n"
  write(sf, script); lab.exec("chmod +x " .. q(sf))
  lab.exec("sh " .. q(sf), { timeout = (opts2.timeout or 120) + 30 })
  local code = tonumber((read(work .. "/out/" .. tag .. ".code") or ""):match("%d+") or "")
  local tt = read(tf) or ""
  local el, us, sys, rss = tt:match("([%d%.]+) ([%d%.]+) ([%d%.]+) (%d+)")
  return code, read(out) or "", read(err) or "", tonumber(el), tonumber(rss), tonumber(us), tonumber(sys)
end
local function run_samples(cmd, tag, samples, opts2)
  local vals, rssvals, last_rc, last_out = {}, {}, nil, nil
  for i = 1, samples do
    local rc, out, _, el, rss = timed(cmd, tag .. "-" .. i, opts2)
    last_rc, last_out = rc, out
    if el then vals[#vals + 1] = el * 1000 end
    if rss then rssvals[#rssvals + 1] = rss end
  end
  return last_rc, last_out, stats(vals), stats(rssvals)
end

-- Workloads.
local workloads = {
  { name = "startup", src = "print(0)\n" },
  { name = "fib", src = [[
local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
print(fib(22))
]] },
  { name = "tables", src = [[
local sum = 0
for i = 1, 60000 do
  local t = { i, i + 1, i + 2 }
  sum = sum + t[1] + t[3]
end
print(sum)
]] },
  { name = "strings", src = [[
local parts = {}
for i = 1, 12000 do parts[#parts + 1] = tostring(i) end
local s = table.concat(parts, ",")
print(#s, s:sub(1, 10))
]] },
  { name = "gc", src = [[
local x = {}
for i = 1, 50000 do x[i] = { i } end
collectgarbage()
collectgarbage()
print(#x)
]] },
  { name = "compile_workload", src = [[
local function map(t, f)
  local r = {}
  for i = 1, #t do r[i] = f(t[i]) end
  return r
end
local function fold(t, init, f)
  local acc = init
  for i = 1, #t do acc = f(acc, t[i]) end
  return acc
end
local data = {}
for i = 1, 200 do data[i] = i * 3 end
local out = map(data, function(x) return x + 1 end)
local sum = fold(out, 0, function(a, b) return a + b end)
local tbl = setmetatable({}, { __index = function(_, k) return k * 2 end })
print(sum, tbl[21])
]] },
}
for _, w in ipairs(workloads) do
  w.path = work .. "/src/" .. w.name .. ".lua"
  write(w.path, w.src)
end

local puc = lab.reference
local has_luajit = lab.exec("which luajit >/dev/null 2>&1") == 0
local systems = {
  { name = "puc", kind = "interp", cmd = q(puc) },
}
if has_luajit then systems[#systems + 1] = { name = "luajit", kind = "interp", cmd = "luajit" } end

local function cli(root) return root .. "/compiler/tools/luanc.lua" end
local function compile_tree(tree, root, workload, outfile)
  local cmd = string.format("%s %s compile %s -O1 -o %s",
    q(lab.host_lua), q(cli(root)), q(workload.path), q(outfile))
  local rc, out, err, el, rss = timed(cmd, tree .. "-compile-" .. workload.name,
    { timeout = 180 })
  return rc, err, el, rss
end

local results = { execution = {}, compile = {}, e2e = {}, dynamic = {}, gc = {} }
local metadata = { has_luajit = has_luajit, samples = opts.samples,
  host = {
    cpu = (read("/proc/cpuinfo") or ""):match("model name%s*:%s*([^\n]+)") or "unknown",
    os = (function()
      local p = io.popen("uname -srmo"); local s = p and p:read("*a") or ""; if p then p:close() end
      return s:gsub("%s+$", "")
    end)(),
  } }

-- Reference outputs.
local ref = {}
for _, w in ipairs(workloads) do
  local rc, out = lab.exec(q(puc) .. " " .. q(w.path), { timeout = 60 })
  ref[w.name] = { rc = rc, out = out }
end

-- Compile strict executables for previous and candidate trees (the larger
-- compile_workload is measured for compile cost only; it is not run).
local exe = { prev = {}, cand = {} }
for _, w in ipairs(workloads) do
  for _, tree in ipairs({ "prev", "cand" }) do
    local root = tree == "prev" and prev or cand
    local outfile = string.format("%s/%s/%s", work .. "/build", tree, w.name)
    lab.mkdirp(work .. "/build/" .. tree)
    local rc, err, el, rss = compile_tree(tree, root, w, outfile)
    local _, size_out = lab.exec("stat -c %s " .. q(outfile))
    local size = tonumber((size_out or ""):match("%d+") or "0") or 0
    results.compile[#results.compile + 1] = {
      tree = tree, workload = w.name, rc = rc, seconds = el, rss_kb = rss,
      exe_bytes = size, detail = rc ~= 0 and (err or ""):sub(1, 160) or "",
    }
    if rc == 0 and w.name ~= "compile_workload" then exe[tree][w.name] = outfile end
  end
end

-- Startup and warm execution (all engines).
for _, w in ipairs(workloads) do
  if w.name ~= "compile_workload" then
    local systems_w = {}
    for _, s in ipairs(systems) do systems_w[#systems_w + 1] = s end
    if exe.prev[w.name] then systems_w[#systems_w + 1] = { name = "luanc_prev", kind = "exe", cmd = q(exe.prev[w.name]) } end
    if exe.cand[w.name] then systems_w[#systems_w + 1] = { name = "luanc_cand", kind = "exe", cmd = q(exe.cand[w.name]) } end
    for _, sys in ipairs(systems_w) do
      local cmd = sys.name == "puc" and (q(puc) .. " " .. q(w.path)) or
        (sys.name == "luajit" and ("luajit " .. q(w.path)) or sys.cmd)
      local rc, out, st, rss = run_samples(cmd, "exec-" .. w.name .. "-" .. sys.name, opts.samples, { timeout = 120 })
      local ok = rc == ref[w.name].rc and out == ref[w.name].out
      results.execution[#results.execution + 1] = {
        workload = w.name, engine = sys.name, valid = ok, rc = rc,
        ms = ok and st or nil, rss_kb = ok and rss or nil,
      }
    end
  end
end

-- End-to-end (compile + run) for Luanc trees on a representative workload.
for _, tree in ipairs({ "prev", "cand" }) do
  local root = tree == "prev" and prev or cand
  for _, name in ipairs({ "fib" }) do
    local w = workloads[3] -- fib is index 2? find by name below
    for _, ww in ipairs(workloads) do if ww.name == name then w = ww end end
    local vals = {}
    for i = 1, opts.samples do
      local outfile = string.format("%s/e2e-%s-%s-%d", work .. "/build", tree, name, i)
      local cmd = string.format("%s %s compile %s -O1 -o %s && %s",
        q(lab.host_lua), q(cli(root)), q(w.path), q(outfile), q(outfile))
      local rc, out, _, el = timed(cmd, "e2e-" .. tree .. "-" .. name .. "-" .. i, { timeout = 180 })
      if rc == 0 and out == ref[name].out and el then vals[#vals + 1] = el * 1000 end
    end
    results.e2e[#results.e2e + 1] = { tree = tree, workload = name, ms = stats(vals) }
  end
end

-- GC behaviour: normal vs LUANC_GCSTRESS=50 for both Luanc trees (same
-- workload), plus PUC/LuaJIT normal as context; report only validated runs.
for _, name in ipairs({ "gc" }) do
  local w
  for _, ww in ipairs(workloads) do if ww.name == name then w = ww end end
  local cases = {
    { engine = "puc", cmd = q(puc) .. " " .. q(w.path), env = "" },
  }
  if has_luajit then cases[#cases + 1] = { engine = "luajit", cmd = "luajit " .. q(w.path), env = "" } end
  for _, tree in ipairs({ "prev", "cand" }) do
    local e = exe[tree][name]
    if e then
      cases[#cases + 1] = { engine = "luanc_" .. tree, cmd = q(e), env = "" }
      cases[#cases + 1] = { engine = "luanc_" .. tree .. "_gcstress50", cmd = q(e), env = "LUANC_GCSTRESS=50" }
    end
  end
  for _, c in ipairs(cases) do
    local cmd = c.env ~= "" and ("env " .. c.env .. " " .. c.cmd) or c.cmd
    local rc, out, st, rss = run_samples(cmd, "gc-" .. c.engine, opts.samples, { timeout = 120 })
    local ok = rc == ref[name].rc and out == ref[name].out
    results.gc[#results.gc + 1] = { engine = c.engine, valid = ok, ms = ok and st or nil,
      rss_kb = ok and rss or nil }
  end
end

-- Dynamic backend workload: N unique load() chunks compiled at run time,
-- then loaded again (warm cache). Uses native CLI per tree (built once);
-- cold/warm cache dirs and storage are measured separately.
local N = 12
local dyn_src = work .. "/src/dyn_workload.lua"
local dyn_lines = {
  "local N = " .. N,
  "local keep = {}",
  "for i = 1, N do",
  "  local f = assert(load('return ' .. i .. ' * 7'))",
  "  assert(f() == i * 7)",
  "  keep[i] = f",
  "end",
  "for i = 1, N do assert(load('return ' .. i .. ' * 7')() == i * 7) end",
  "print('dyn', N, #keep)",
}
write(dyn_src, table.concat(dyn_lines, "\n") .. "\n")
local dyn_ref_rc, dyn_ref_out = lab.exec(q(puc) .. " " .. q(dyn_src), { timeout = 60 })
local function build_native_cli(root, tag)
  local out = work .. "/out/luanc-cli-" .. tag
  local cmd = string.format("%s %s compile %s --root %s -O1 -o %s",
    q(lab.host_lua), q(cli(root)), q(cli(root)), q(root .. "/compiler/src"), q(out))
  local rc, _, _, el = timed(cmd, "cli-" .. tag, { timeout = 300 })
  return rc == 0 and out or nil, el
end
local dyn_exe, dyn_err = {}, {}
for _, tree in ipairs({ "prev", "cand" }) do
  local root = tree == "prev" and prev or cand
  local rc, err, el = timed(string.format("%s %s compile %s --aot=dynamic -O1 -o %s",
    q(lab.host_lua), q(cli(root)), q(dyn_src), q(work .. "/build/dyn-" .. tree)),
    "dyn-compile-" .. tree, { timeout = 180 })
  if rc == 0 then dyn_exe[tree] = work .. "/build/dyn-" .. tree
  else dyn_err[tree] = (err or ""):gsub("%s+", " "):sub(1, 200) end
end
for _, tree in ipairs({ "prev", "cand" }) do
  local ex = dyn_exe[tree]
  if ex then
    local root = tree == "prev" and prev or cand
    local cli_path, cli_el = build_native_cli(root, tree)
    if cli_path then
      local cache = work .. "/dyncache-" .. tree
      local xdg = work .. "/xdg-dyn-" .. tree
      lab.mkdirp(cache); lab.mkdirp(xdg)
      local runtime = root .. "/compiler/src/luanc/backend/c/runtime"
      local env = table.concat({
        "HOME=" .. q(work .. "/home"), "TMPDIR=" .. q(work .. "/build"),
        "XDG_CACHE_HOME=" .. q(xdg), "LUANC_DYNCACHE=" .. q(cache),
        "LUANC_RUNTIME_DIR=" .. q(runtime), "LUANC_BIN=" .. q(cli_path),
      }, " ")
      local cold_cmd = "env " .. env .. " " .. q(ex)
      local crc, cout, _, cel, crss = timed(cold_cmd, "dyn-cold-" .. tree, { timeout = 180 })
      local files_cold = tonumber(cmd_output("find " .. q(cache) .. " -type f | wc -l"):match("%d+") or "0") or 0
      local bytes_cold = tonumber(cmd_output("du -sb " .. q(cache) .. " 2>/dev/null"):match("^(%d+)") or "0") or 0
      local wrc, wout, _, wel, wrss = timed(cold_cmd, "dyn-warm-" .. tree, { timeout = 120 })
      local files_warm = tonumber(cmd_output("find " .. q(cache) .. " -type f | wc -l"):match("%d+") or "0") or 0
      local bytes_warm = tonumber(cmd_output("du -sb " .. q(cache) .. " 2>/dev/null"):match("^(%d+)") or "0") or 0
      results.dynamic[#results.dynamic + 1] = {
        tree = tree, chunks = N, native_cli_build_s = cli_el,
        cold = { rc = crc, valid = crc == dyn_ref_rc and cout == dyn_ref_out,
          seconds = cel, rss_kb = crss, cache_files = files_cold, cache_bytes = bytes_cold },
        warm = { rc = wrc, valid = wrc == dyn_ref_rc and wout == dyn_ref_out,
          seconds = wel, rss_kb = wrss, cache_files = files_warm, cache_bytes = bytes_warm },
        derived_cold_ms_per_chunk = (crc == 0 and wrc == 0 and cel and wel) and ((cel - wel) * 1000 / N) or nil,
      }
    else
      results.dynamic[#results.dynamic + 1] = { tree = tree, chunks = N, error = "native CLI build failed" }
    end
  else
    results.dynamic[#results.dynamic + 1] = { tree = tree, chunks = N,
      error = dyn_err[tree] or "dynamic executable compile failed" }
  end
end

local pass = {
  compile = true, execution = true, dynamic = true,
}
for _, c in ipairs(results.compile) do if c.rc ~= 0 then pass.compile = false end end
for _, e in ipairs(results.execution) do if not e.valid then pass.execution = false end end
for _, d in ipairs(results.dynamic) do
  if d.error or not (d.cold and d.cold.valid and d.warm and d.warm.valid) then pass.dynamic = false end
end

write(opts.json, json.encode({
  pin = { product = lab.pins().product, luanc = lab.pins().luanc,
    prev_luanc = read(prev .. "/.quality-ref") and (read(prev .. "/.quality-ref") or ""):gsub("%s+$", "") or "" },
  metadata = metadata, results = results, validity = pass,
}) .. "\n")
local md = { "# Independent direct-backend performance methodology", "",
  string.format("- Pins: product `%s`, candidate LuaNC `%s`, previous LuaNC `%s`",
    lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7),
    ((read(prev .. "/.quality-ref") or ""):gsub("%s+$", "")):sub(1, 7)),
  string.format("- Host: %s; %s; samples=%d; same runner for all engines; output validated against PUC before timing",
    metadata.host.cpu, metadata.host.os, opts.samples),
  "- Conditions are separate: startup, compile, warm execution, end-to-end, GC normal vs GCSTRESS=50, dynamic cold vs warm cache.",
  "- No arbitrary acceptance thresholds are applied here; medians/min/max are evidence, not a verdict.", "",
  "## Compile latency / peak RSS / real code size (strict compile workload)", "",
  "| Tree | Workload | rc | Seconds | Peak RSS KB | Executable bytes |", "| --- | --- | ---: | ---: | ---: | ---: |" }
for _, c in ipairs(results.compile) do
  md[#md + 1] = string.format("| %s | %s | %d | %s | %s | %d |", c.tree, c.workload, c.rc,
    c.seconds and string.format("%.3f", c.seconds) or "-", tostring(c.rss_kb or "-"), c.exe_bytes or 0)
end
md[#md + 1] = ""
md[#md + 1] = "## Warm execution (median ms, min–max; peak RSS KB)"
md[#md + 1] = ""
md[#md + 1] = "| Workload | Engine | Valid | Median ms | Min–Max ms | Peak RSS KB |"
md[#md + 1] = "| --- | --- | --- | ---: | --- | ---: |"
for _, e in ipairs(results.execution) do
  local ms = (e.ms and e.ms.median) and string.format("%.1f", e.ms.median) or "-"
  local range = (e.ms and e.ms.median) and string.format("%.1f–%.1f", e.ms.min, e.ms.max) or "-"
  local rss = (e.rss_kb and e.rss_kb.median) and string.format("%.0f", e.rss_kb.median) or "-"
  md[#md + 1] = string.format("| %s | %s | %s | %s | %s | %s |", e.workload, e.engine,
    tostring(e.valid), ms, range, rss)
end
md[#md + 1] = ""
md[#md + 1] = "## End-to-end (compile + first run, median ms)"
md[#md + 1] = ""
md[#md + 1] = "| Tree | Workload | Median ms | Min–Max |"
md[#md + 1] = "| --- | --- | ---: | --- |"
for _, e in ipairs(results.e2e) do
  local ms = e.ms.median and string.format("%.1f", e.ms.median) or "-"
  local rg = e.ms.median and string.format("%.1f–%.1f", e.ms.min, e.ms.max) or "-"
  md[#md + 1] = string.format("| %s | %s | %s | %s |", e.tree, e.workload, ms, rg)
end
md[#md + 1] = ""
md[#md + 1] = "## GC workload: normal vs LUANC_GCSTRESS=50"
md[#md + 1] = ""
md[#md + 1] = "| Engine | Valid | Median ms | Min–Max | Peak RSS KB |"
md[#md + 1] = "| --- | --- | ---: | --- | ---: |"
for _, g in ipairs(results.gc) do
  local ms = (g.ms and g.ms.median) and string.format("%.1f", g.ms.median) or "-"
  local rg = (g.ms and g.ms.median) and string.format("%.1f–%.1f", g.ms.min, g.ms.max) or "-"
  local rss = (g.rss_kb and g.rss_kb.median) and string.format("%.0f", g.rss_kb.median) or "-"
  md[#md + 1] = string.format("| %s | %s | %s | %s | %s |", g.engine, tostring(g.valid), ms, rg, rss)
end
md[#md + 1] = ""
md[#md + 1] = "## Dynamic runtime chunks (N unique + N warm loads)"
md[#md + 1] = ""
md[#md + 1] = "| Tree | Cold valid | Cold s | Cold RSS KB | Warm valid | Warm s | Warm RSS KB | Cache files cold→warm | Cache bytes cold→warm | Derived cold ms/chunk |"
md[#md + 1] = "| --- | --- | ---: | ---: | --- | ---: | ---: | --- | --- | ---: |"
for _, d in ipairs(results.dynamic) do
  if d.error then
    md[#md + 1] = string.format("| %s | ERROR: %s | - | - | - | - | - | - | - | - |", d.tree, d.error)
  else
    md[#md + 1] = string.format("| %s | %s | %.3f | %s | %s | %.3f | %s | %d→%d | %d→%d | %s |",
      d.tree, tostring(d.cold.valid), d.cold.seconds or -1, tostring(d.cold.rss_kb or "-"),
      tostring(d.warm.valid), d.warm.seconds or -1, tostring(d.warm.rss_kb or "-"),
      d.cold.cache_files, d.warm.cache_files, d.cold.cache_bytes, d.warm.cache_bytes,
      d.derived_cold_ms_per_chunk and string.format("%.2f", d.derived_cold_ms_per_chunk) or "-")
  end
end
md[#md + 1] = ""
md[#md + 1] = "Validity: compile=" .. tostring(pass.compile) .. ", execution=" .. tostring(pass.execution)
  .. ", dynamic=" .. tostring(pass.dynamic)
write(opts.md, table.concat(md, "\n") .. "\n")
print("validity: compile=" .. tostring(pass.compile) .. " execution=" .. tostring(pass.execution)
  .. " dynamic=" .. tostring(pass.dynamic))
os.exit((pass.compile and pass.execution and pass.dynamic) and 0 or 1)
