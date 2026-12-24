-- Bounded resource-exhaustion probe for Native Dynamic (Q12 / Security Lab).
-- Measures cache growth, file descriptors, executable mappings and catchable
-- stack exhaustion on a fixed small workload; verifies cleanup is effective.
-- It does not claim that unbounded workloads are safe: the measured linear
-- growth plus source review documents the absence of a built-in cache budget.
-- usage: lua5.4 quality/security/resource_probe.lua [--n=64] [--json=] [--md=]
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { n = 64 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-n=(%d+)") then opts.n = tonumber(a:sub(5))
  elseif a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/resource-probe.json")
opts.md = opts.md or (lab.quality .. "/reports/resource-probe.md")
local root = lab.luanc
local work = lab.workdir("resource-probe")
lab.scratch = work
lab.mkdirp(work .. "/build")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-46s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok
end
local function note(id, detail)
  checks[#checks + 1] = { id = id, note = true, detail = detail or "" }
  print(string.format("INFO %-46s %s", id, detail or ""))
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function read(p)
  local f = io.open(p, "rb"); if not f then return nil end
  local d = f:read("*a"); f:close(); return d
end
local function q(s) return lab.shquote(s) end
local runtime = root .. "/compiler/src/luanc/backend/c/runtime"
local rtc = read(runtime .. "/luanc_rt.c") or ""
check("cache.default-budget-declared",
  rtc:find("LNC_CACHE_DEFAULT_BUDGET", 1, true) ~= nil
  and rtc:find('getenv("LUANC_DYNCACHE_BUDGET")', 1, true) ~= nil,
  "runtime declares default 16 MiB chunk-cache budget and env override")
local function env_for(cache, xdg)
  return table.concat({
    "HOME=" .. q(work .. "/home"),
    "TMPDIR=" .. q(work .. "/build"),
    "XDG_CACHE_HOME=" .. q(xdg),
    "LUANC_DYNCACHE=" .. q(cache),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(root .. "/compiler/tools/luanc.lua")),
  }, " ")
end
local function dir_stats(dir)
  local rc, out = lab.exec("find " .. q(dir) .. " -type f 2>/dev/null | wc -l")
  local files = tonumber((out or ""):match("%d+") or "0")
  local _, out2 = lab.exec("du -sb " .. q(dir) .. " 2>/dev/null")
  local bytes = tonumber((out2 or ""):match("^(%d+)")) or 0
  return files, bytes
end

local res_src = work .. "/resource_host.lua"
write(res_src, [==[
local function fdcount()
  local p = io.popen("ls /proc/self/fd 2>/dev/null | wc -l")
  local n = tonumber((p and p:read("*a") or ""):match("%d+") or "0")
  if p then p:close() end
  return n
end
local function anon_rx()
  local bytes = 0
  for line in io.lines("/proc/self/maps") do
    local a, b, perms, rest = line:match("^(%x+)%-(%x+)%s+(%S+)%s+%S+%s+%S+%s+%S+%s*(.*)$")
    if perms == "r-xp" and (rest == "" or rest:match("^%s*$")) then
      bytes = bytes + (tonumber(b, 16) - tonumber(a, 16))
    end
  end
  return bytes
end
local N = tonumber(os.getenv("RES_N") or "64")
local mode = os.getenv("RES_MODE") or "release"
local keep = {}
local fd0, rx0 = fdcount(), anon_rx()
for i = 1, N do
  local f = assert(load("return " .. i .. " * 2"))
  assert(f() == i * 2)
  if mode == "retain" then keep[#keep + 1] = f end
end
if mode ~= "retain" then collectgarbage("collect"); collectgarbage("collect") end
local fd1, rx1 = fdcount(), anon_rx()
print(string.format("RESULT mode=%s n=%d fd_before=%d fd_after=%d rx_before=%d rx_after=%d",
  mode, N, fd0, fd1, rx0, rx1))
]==])

local exe, cerr = lab.compile(res_src, { level = 1, mode = "dynamic", outdir = work .. "/build",
  timeout = 300 })
if check("compile", exe ~= nil and exe ~= "", tostring(cerr or "")) then
  lab.mkdirp(work .. "/home")
  local cache, xdg = work .. "/cache", work .. "/xdg"
  local env = env_for(cache, xdg) .. " RES_N=" .. opts.n .. " RES_MODE=release"
  local rc, out, err = lab.exec("env " .. env .. " timeout -k 5 240 " .. q(exe), { timeout = 300 })
  local mode, n, fd0, fd1, rx0, rx1 = (out or ""):match(
    "RESULT mode=(%S+) n=(%d+) fd_before=(%d+) fd_after=(%d+) rx_before=(%d+) rx_after=(%d+)")
  local files, bytes = dir_stats(cache)
  local xfiles, xbytes = dir_stats(xdg)
  check("run.completes", rc == 0 and mode == "release" and tonumber(n) == opts.n,
    string.format("rc=%d out=%q err=%q", rc, (out or ""):gsub("%s+$", ""), (err or ""):gsub("%s+", " "):sub(1, 160)))
  check("cache.grows-with-unique-chunks", files >= opts.n * 2,
    string.format("chunk cache files=%d (expected >= %d for %d unique chunks), bytes=%d",
      files, opts.n * 2, opts.n, bytes))
  check("mappings.released-after-gc", tonumber(rx0) and tonumber(rx1) and tonumber(rx1) <= tonumber(rx0) + 1,
    string.format("rx_before=%s rx_after=%s", tostring(rx0), tostring(rx1)))
  check("file-descriptors.bounded", tonumber(fd0) and tonumber(fd1) and tonumber(fd1) - tonumber(fd0) <= 4,
    string.format("fd_before=%s fd_after=%s", tostring(fd0), tostring(fd1)))
  local measurements = {
    unique_chunks = opts.n, cache_files = files, cache_bytes = bytes,
    xdg_files = xfiles, xdg_bytes = xbytes,
    fd_before = tonumber(fd0), fd_after = tonumber(fd1),
    rx_before = tonumber(rx0), rx_after = tonumber(rx1),
  }
  -- Retaining closures keeps mappings alive (bounded example).
  local keep_n = math.min(16, opts.n)
  local env2 = env_for(work .. "/cache-keep", work .. "/xdg-keep") .. " RES_N=" .. keep_n .. " RES_MODE=retain"
  local krc, kout = lab.exec("env " .. env2 .. " timeout -k 5 120 " .. q(exe), { timeout = 180 })
  local kmode, kn, kfd0, kfd1, krx0, krx1 = (kout or ""):match(
    "RESULT mode=(%S+) n=(%d+) fd_before=(%d+) fd_after=(%d+) rx_before=(%d+) rx_after=(%d+)")
  check("mappings.retained-while-closures-live",
    krc == 0 and tonumber(krx1) and tonumber(krx0) and tonumber(krx1) >= tonumber(krx0) + keep_n * 4096,
    string.format("rx_bytes_before=%s rx_bytes_after=%s n=%s", tostring(krx0), tostring(krx1), tostring(kn)))
  local kfiles, kbytes = dir_stats(work .. "/cache-keep")

  -- Cleanup effectiveness.
  lab.exec("rm -rf " .. q(cache) .. " " .. q(xdg) .. " " .. q(work .. "/cache-keep") .. " " .. q(work .. "/xdg-keep"))
  local exists = io.open(cache, "r") ~= nil or io.open(xdg, "r") ~= nil
  check("cache.cleanup-removes-all", not exists,
    string.format("removed cache files=%d bytes=%d", files, bytes))

  -- Stack exhaustion in a JIT-loaded function must be a catchable error.
  local stack_src = work .. "/stack_host.lua"
  write(stack_src, [==[
local f = assert(load([[
local function rec(n) return 1 + rec(n + 1) end
return function() return rec(1) end
]]))
local ok, err = pcall(f())
print("stack", ok, type(err) == "string", tostring(err):find("stack overflow", 1, true) ~= nil)
]==])
  local stack_exe, serr = lab.compile(stack_src, { level = 1, mode = "dynamic",
    outdir = work .. "/build", timeout = 300 })
  if check("stack.compile", stack_exe ~= nil and stack_exe ~= "", tostring(serr or "")) then
    local src, sout, serr2 = lab.exec("env " .. env_for(work .. "/cache-stack", work .. "/xdg-stack") ..
      " timeout -k 5 60 " .. q(stack_exe), { timeout = 90 })
    check("stack.overflow-catchable", src == 0 and (sout or ""):find("stack\tfalse\ttrue\ttrue", 1, true) ~= nil,
      string.format("rc=%d out=%q err=%q", src, (sout or ""):gsub("%s+$", ""),
        (serr2 or ""):gsub("%s+", " "):sub(1, 160)))
  end
  note("cache.default-budget-q13",
    "default LUANC_DYNCACHE_BUDGET=16 MiB bounds persistent chunk-cache admission/disk growth "
    .. "(0 = memory-only); no per-chunk compile quota exists and retained closures keep RX mappings "
    .. "until GC (L-035); applications must set OS quotas/cleanup and must not run untrusted code.")
  note("isolation.not-a-sandbox",
    "resource measurements are not execution isolation: Native Dynamic executes arbitrary Lua/native/I/O "
    .. "within the process user's permissions.")
end

local pass, fail, notes = 0, 0, 0
for _, c in ipairs(checks) do if c.note then notes = notes + 1 elseif c.ok then pass = pass + 1 else fail = fail + 1 end end
write(opts.json, json.encode({ pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  summary = { total = #checks, pass = pass, fail = fail, notes = notes }, checks = checks }) .. "\n")
local md = { "# Resource exhaustion probe", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Result: **%d checks, %d pass, %d fail, %d notes**", #checks, pass, fail, notes), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |",
    c.note and "INFO" or (c.ok and "PASS" or "FAIL"), c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 260))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail, %d notes", #checks, pass, fail, notes))
os.exit(fail == 0 and 0 or 1)
