-- Q13 independent JIT/runtime security audit (x86-64 and AArch64 contract).
-- Static checks are paired with executable-memory, cache-permission,
-- corruption and strict-artifact probes. It records hardening notes without
-- turning them into passes.
--
-- usage: lua5.4 quality/security/q13_jit_audit.lua --json=PATH --md=PATH
local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path
local lab = require("lab")
local json = require("json")
local opts = { timeout = 300 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  end
end
opts.json = opts.json or (lab.quality .. "/reports/q13-jit-audit.json")
opts.md = opts.md or (lab.quality .. "/reports/q13-jit-audit.md")
local root = lab.luanc
local work = lab.workdir("q13-jit-audit")
lab.scratch = work
lab.mkdirp(work .. "/build")
lab.mkdirp(work .. "/home")
local checks = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-48s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok
end
local function note(id, detail)
  checks[#checks + 1] = { id = id, ok = true, note = true, detail = detail or "" }
  print(string.format("INFO %-48s %s", id, detail or ""))
end
local function write(p, d) local f = assert(io.open(p, "wb")); f:write(d); f:close() end
local function read(p) local f = io.open(p, "rb"); if not f then return nil end; local d = f:read("*a"); f:close(); return d end
local function q(s) return lab.shquote(s) end
local runtime = root .. "/compiler/src/luanc/backend/c/runtime"
local rtc = read(runtime .. "/luanc_rt.c") or ""
local x64 = read(root .. "/compiler/src/luanc/backend/x64/emit.lua") or ""
local arm = read(root .. "/compiler/src/luanc/backend/arm64/emit.lua") or ""

check("static.no-WX-combination", rtc:find("PROT_WRITE%s*|%s*PROT_EXEC") == nil
  and rtc:find("PROT_READ%s*|%s*PROT_WRITE%s*|%s*PROT_EXEC") == nil,
  "no PROT_WRITE|PROT_EXEC mask")
check("static.initial-mmap-RW", rtc:find("mmap%(NULL,%s*maplen,%s*PROT_READ%s*|%s*PROT_WRITE") ~= nil,
  "anonymous mapping starts readable/writable")
check("static.final-mprotect-RX", rtc:find("mprotect%(mem,%s*maplen,%s*PROT_READ%s*|%s*PROT_EXEC%)") ~= nil,
  "final grant is PROT_READ|PROT_EXEC")
check("static.mprotect-failure-unmaps", rtc:find("if%s*%(mprotect%(mem, maplen, PROT_READ | PROT_EXEC%) != 0%)") ~= nil,
  "failed mprotect unmaps before returning error")
check("static.x64-and-arm64-guards",
  rtc:find("__x86_64__", 1, true) ~= nil and rtc:find("__aarch64__", 1, true) ~= nil
  and x64:find("LNCJIT1", 1, true) ~= nil and arm:find("LNCJIT1", 1, true) ~= nil,
  "both arch backends present")
check("static.aarch64-icache-sync", rtc:find("__builtin___clear_cache", 1, true) ~= nil,
  "clear_cache after writing AArch64 code")
check("static.cache-owner-mode-check",
  rtc:find("S_ISDIR") ~= nil and rtc:find("st_uid != geteuid") ~= nil
  and rtc:find("st_mode & 0022") ~= nil,
  "private cache checks reject non-dir/other-owner/group-world-writable")
check("static.cache-created-0700", rtc:find("mkdir%(tmp, 0700%)") ~= nil, "0700 directories")
check("static.chunk-hash-verified", rtc:find("hash64%(so, solen") ~= nil
  and rtc:find("memcmp%(want, hex") ~= nil,
  "chunk cache entry verified against full content hash")
check("static.cache-budget-present",
  rtc:find("LNC_CACHE_DEFAULT_BUDGET %(16ULL %* 1024ULL %* 1024ULL%)") ~= nil
  and rtc:find('getenv("LUANC_DYNCACHE_BUDGET")', 1, true) ~= nil
  and rtc:find("lnc_cache_reserve", 1, true) ~= nil,
  "default 16 MiB admission budget + env override")
check("static.parser-v3-64bit-offset-bounds",
  rtc:find("version != 3", 1, true) ~= nil
  and rtc:find("(uint64_t)entry_desc + 72 > data_size", 1, true) ~= nil
  and rtc:find("(uint64_t)ftab_off + (uint64_t)nfuncs * 16 > data_size", 1, true) ~= nil,
  "LNCJIT1 v3 descriptor/table/source ranges checked in 64-bit arithmetic")
note("trust.fastlib-cache",
  "lnc_jit_load_fastlib still dlopen()s fast-<key>.so after ABI/runtime checks without a full-content hash; SEC-002 remains a low hardening item")
note("trust.parser-hardening",
  "SEC-003 partially addressed (64-bit descriptor/table/source and fixup offsets); alignment/overlap coverage is not claimed")
note("runtime.no-sandbox", "Native Dynamic executes valid code with process privileges; cache/ABI checks are compatibility/integrity, not isolation")
note("static.close-state-head-read",
  "lnc_jit_closestate still reads head->kind after freeing nodes; SEC-008 acceptance is decided by executed sanitizer evidence")
note("sanitizer.fastlib-flags",
  "internal fastlib build strips LUANC_CFLAGS; host runtime/helpers and the JIT harness remain sanitized (documented coverage scope)")

-- Executable-memory mapping / W^X probe in a dynamic host.
local maps_src = work .. "/maps_probe.lua"
write(maps_src, [==[
local function scan()
  local rx, rwx = 0, 0
  for line in io.lines("/proc/self/maps") do
    local perms, rest = line:match("^%x+%-%x+%s+(%S+)%s+%S+%s+%S+%s+%S+%s*(.*)$")
    if perms then
      if perms:find("w", 1, true) and perms:find("x", 1, true) then rwx = rwx + 1 end
      if perms == "r-xp" and (rest == "" or rest:match("^%s*$")) then rx = rx + 1 end
    end
  end
  return rx, rwx
end
local loadd = load
local b, bw = scan()
local f1 = assert(loadd("local a = ...; return function(x) return a + x end"))(7)
local f2 = assert(loadd("return 21 * 2"))
local a, aw = scan()
local v1, v2 = f1(35), f2()
f1, f2 = nil, nil
collectgarbage("collect"); collectgarbage("collect")
local c, cw = scan()
print(string.format("maps before=%d after=%d after_gc=%d rwx=%d,%d,%d values=%d,%d",
  b, a, c, bw, aw, cw, v1, v2))
]==])
local maps_exe, merr = lab.compile(maps_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout })
if check("maps.compile", maps_exe ~= nil and maps_exe ~= "", tostring(merr or "")) then
  local env = table.concat({
    "HOME=" .. q(work .. "/home"), "TMPDIR=" .. q(work .. "/build"),
    "XDG_CACHE_HOME=" .. q(work .. "/xdg-maps"),
    "LUANC_DYNCACHE=" .. q(work .. "/cache-maps"),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(root .. "/compiler/tools/luanc.lua")),
  }, " ")
  local rc, out, err = lab.exec("env " .. env .. " timeout -k 5 120 " .. q(maps_exe), { timeout = 150 })
  local b, a, c, w1, w2, w3, v1, v2 =
    (out or ""):match("maps before=(%d+) after=(%d+) after_gc=(%d+) rwx=(%d+),(%d+),(%d+) values=(%d+),(%d+)")
  check("maps.anonymous-rx-appears", rc == 0 and tonumber(a or -1) > tonumber(b or 0),
    (out or ""):gsub("%s+$", ""):sub(1, 200))
  check("maps.values-correct", tonumber(v1 or -1) == 42 and tonumber(v2 or -1) == 42,
    string.format("v1=%s v2=%s", tostring(v1), tostring(v2)))
  check("maps.no-RWX-mapping", tonumber(w1 or 1) == 0 and tonumber(w2 or 1) == 0 and tonumber(w3 or 1) == 0,
    string.format("rwx=%s,%s,%s", tostring(w1), tostring(w2), tostring(w3)))
  check("maps.released-after-GC", tonumber(c or -1) < tonumber(a or -1),
    string.format("after=%s after_gc=%s", tostring(a), tostring(c)))
  if rc ~= 0 then print("maps stderr: " .. (err or ""):sub(-400)) end
end

-- Cache permission / symlink / insecure fastlib / corruption probes.
local perm_src = work .. "/perm_probe.lua"
write(perm_src, [[
local loadd = load
local f, e = loadd("return 1")
print("load", f == nil, type(e) == "string", (type(e) == "string" and e:find("not private", 1, true) ~= nil) or false)
]])
local perm_exe, perr = lab.compile(perm_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout })
if check("perm.compile", perm_exe ~= nil and perm_exe ~= "", tostring(perr or "")) then
  local function run_perm(cache, xdg, extra)
    local env = table.concat({
      "HOME=" .. q(work .. "/home"), "TMPDIR=" .. q(work .. "/build"),
      "XDG_CACHE_HOME=" .. q(xdg), "LUANC_DYNCACHE=" .. q(cache),
      "LUANC_RUNTIME_DIR=" .. q(runtime),
      "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(root .. "/compiler/tools/luanc.lua")),
    }, " ")
    if extra and extra ~= "" then env = env .. " " .. extra end
    return lab.exec("env " .. env .. " timeout -k 5 60 " .. q(perm_exe), { timeout = 90 })
  end
  local open = work .. "/open-cache"; lab.mkdirp(open); os.execute("chmod 777 " .. q(open))
  local rc1, out1, err1 = run_perm(open, work .. "/xdg-perm1")
  check("cache.world-writable-refused", rc1 == 0
    and (out1 or ""):find("load\ttrue\ttrue\ttrue", 1, true) ~= nil,
    string.format("rc=%d out=%q err=%q", rc1, (out1 or ""):gsub("%s+$", ""):sub(1, 100),
      (err1 or ""):gsub("%s+", " "):sub(1, 140)))
  local link = work .. "/link-cache"
  os.execute("ln -s " .. q(open) .. " " .. q(link))
  local rc2, out2, err2 = run_perm(link, work .. "/xdg-perm2")
  check("cache.symlink-not-laundered", rc2 == 0
    and (out2 or ""):find("load\ttrue\ttrue\ttrue", 1, true) ~= nil,
    string.format("rc=%d out=%q err=%q", rc2, (out2 or ""):gsub("%s+$", ""):sub(1, 100),
      (err2 or ""):gsub("%s+", " "):sub(1, 140)))
  local xdg3 = work .. "/xdg-perm3"
  lab.mkdirp(xdg3 .. "/luanc/fastlib")
  os.execute("chmod 777 " .. q(xdg3 .. "/luanc/fastlib"))
  local rc3, out3, err3 = run_perm(work .. "/cache-perm3", xdg3)
  local fastfiles = 0
  local p = io.popen("find " .. q(xdg3 .. "/luanc/fastlib") .. " -type f 2>/dev/null | wc -l")
  if p then fastfiles = tonumber((p:read("*a") or ""):match("%d+") or "0"); p:close() end
  check("fastlib.insecure-dir-not-used", rc3 == 0 and fastfiles == 0,
    string.format("rc=%d fastlib_files=%d out=%q err=%q", rc3, fastfiles,
      (out3 or ""):gsub("%s+$", ""):sub(1, 100), (err3 or ""):gsub("%s+", " "):sub(1, 140)))

  local cache4, xdg4 = work .. "/cache-perm4", work .. "/xdg-perm4"
  local good_src = work .. "/good_probe.lua"
  write(good_src, [[local loadd = load; local a = assert(loadd("return 40 + 2")); print("good", a())]])
  local good_exe = lab.compile(good_src, { level = 1, mode = "dynamic", outdir = work .. "/build",
    timeout = opts.timeout })
  if good_exe then
    local env4 = table.concat({
      "HOME=" .. q(work .. "/home"), "TMPDIR=" .. q(work .. "/build"),
      "XDG_CACHE_HOME=" .. q(xdg4), "LUANC_DYNCACHE=" .. q(cache4),
      "LUANC_RUNTIME_DIR=" .. q(runtime),
      "LUANC_BIN=" .. q(lab.host_lua .. " " .. q(root .. "/compiler/tools/luanc.lua")),
    }, " ")
    local g1c, g1o = lab.exec("env " .. env4 .. " " .. q(good_exe), { timeout = 120 })
    local p2 = io.popen("find " .. q(cache4) .. " -name '*.so' 2>/dev/null | head -1")
    local blob = p2 and (p2:read("*l") or "") or ""; if p2 then p2:close() end
    if blob ~= "" then
      local orig = read(blob)
      local fd = assert(io.open(blob, "r+b")); fd:setvbuf("no"); fd:write("\0\0\0\0\0"); fd:close()
      local g2c, g2o = lab.exec("env " .. env4 .. " " .. q(good_exe), { timeout = 120 })
      local repaired = read(blob) == orig
      check("cache.corrupt-rejected-rebuilt", g1c == 0 and g2c == 0 and g2o == g1o and repaired,
        string.format("rc=%d/%d output_match=%s repaired=%s", g1c, g2c, tostring(g2o == g1o), tostring(repaired)))
    else
      check("cache.corrupt-rejected-rebuilt", false, "no cached blob produced")
    end
  else
    check("cache.corrupt-rejected-rebuilt", false, "good probe compile failed")
  end
end

-- Strict AOT artifact independence.
local strict_src = work .. "/strict_boundary.lua"
write(strict_src, [[
local s = "return " .. tostring(1)
local f, e = load(s)
print("strict-load", f == nil, type(e) == "string")
local ok, msg = pcall(string.dump, function() return 1 end)
print("strict-dump", ok, type(msg) == "string")
]])
local strict_exe, serr = lab.compile(strict_src, { level = 1, outdir = work .. "/build",
  timeout = opts.timeout })
if check("strict.compile", strict_exe ~= nil and strict_exe ~= "", tostring(serr or "")) then
  local sc, so = lab.exec(q(strict_exe), { timeout = 60 })
  check("strict.dynamic-refused", sc == 0 and (so or ""):find("strict-load\ttrue\ttrue", 1, true) ~= nil
    and (so or ""):find("strict-dump\tfalse\ttrue", 1, true) ~= nil,
    (so or ""):gsub("\n", "|"))
  local bytes = read(strict_exe) or ""
  check("strict.no-JIT-artifacts", bytes:find("LNCJIT1", 1, true) == nil
    and bytes:find("fastlib", 1, true) == nil and bytes:find("lnc_jit_install", 1, true) == nil,
    "no LNCJIT1/fastlib/jit-install markers in strict executable")
end

local pass, fail, notes = 0, 0, 0
for _, c in ipairs(checks) do
  if c.note then notes = notes + 1 elseif c.ok then pass = pass + 1 else fail = fail + 1 end
end
write(opts.json, json.encode({ pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  summary = { total = #checks, pass = pass, fail = fail, notes = notes }, checks = checks }) .. "\n")
local md = { "# Q13 independent JIT/runtime security audit", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Result: **%d checks, %d pass, %d fail, %d notes**", #checks, pass, fail, notes), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |",
    c.note and "INFO" or (c.ok and "PASS" or "FAIL"), c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 280))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail, %d notes", #checks, pass, fail, notes))
os.exit(fail == 0 and 0 or 1)
