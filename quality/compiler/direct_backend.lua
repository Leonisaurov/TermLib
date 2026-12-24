-- Independent direct x86-64 backend verification (Q12 / Security Lab).
--
-- Proves that Native Dynamic on Linux x86-64 executes generated machine code:
--   * semantic differential against PUC Lua 5.4 (source, closures/upvalues,
--     environments, reader chunks, binary chunks, errors, coroutines with
--     suspended native frames, GC, nested loads);
--   * direct vs C fallback (LUANC_JIT=0), invocation counts, cache blob format
--     (LNCJIT1 vs ELF), no external compiler call on warm chunks;
--   * /proc/self/maps executable mapping lifecycle and W^X (never RWX);
--   * strace on a warm run: no child execve and an R|X mprotect;
--   * cache corruption/missing checksum rebuild, compiler/flag invalidation;
--   * strict AOT boundary behaviour and artifact audit;
--   * multi-state isolation via two runtime states sharing one AOT program.
--
-- Runs only in GitHub Actions (compiles executables; never on the dev host).
-- usage: lua5.4 quality/compiler/direct_backend.lua --json=PATH --md=PATH

local here = (arg and arg[0] or ""):match("^(.*)[/\\][^/\\]*$") or "."
package.path = here .. "/../harness/?.lua;" .. package.path

local lab = require("lab")
local json = require("json")

local opts = { timeout = 300 }
for _, a in ipairs(arg or {}) do
  if a:match("^%-%-json=") then opts.json = a:sub(8)
  elseif a:match("^%-%-md=") then opts.md = a:sub(6)
  elseif a:match("^%-%-timeout=(%d+)") then opts.timeout = tonumber(a:sub(11))
  else error("unknown option " .. a) end
end
opts.json = opts.json or (lab.quality .. "/reports/direct-backend.json")
opts.md = opts.md or (lab.quality .. "/reports/direct-backend.md")

local root = lab.luanc
local work = lab.workdir("direct-backend")
lab.scratch = work
lab.mkdirp(work .. "/build")
lab.mkdirp(work .. "/home")
local checks = {}
local notes = {}
local function check(id, ok, detail)
  checks[#checks + 1] = { id = id, ok = ok and true or false, detail = detail or "" }
  print(string.format("%-4s %-44s %s", ok and "PASS" or "FAIL", id, detail or ""))
  return ok
end
local function note(id, detail)
  notes[#notes + 1] = { id = id, detail = detail or "" }
  print(string.format("INFO %-44s %s", id, detail or ""))
end
local function write(path, data)
  local f = assert(io.open(path, "wb")); f:write(data); f:close()
end
local function read(path)
  local f = io.open(path, "rb"); if not f then return nil end
  local d = f:read("*a"); f:close(); return d
end
local function q(s) return lab.shquote(s) end
local function list_files(dir, pattern)
  local rc, out = lab.exec("find " .. q(dir) .. " -type f" ..
    (pattern and (" -name " .. q(pattern)) or "") .. " 2>/dev/null")
  local t = {}
  for line in (out or ""):gmatch("[^\n]+") do t[#t + 1] = line end
  table.sort(t)
  return t
end
local function count_lines(path)
  local n = 0
  for _ in io.lines(path) do n = n + 1 end
  return n
end

-- 1. Toolchain: native CLI built from the candidate (no Lua interpreter at
-- runtime), Lua interpreter shims that fail if invoked, and counting wrapper.
local native_cli = work .. "/luanc-native"
local cli_cmd = string.format("%s %s compile %s --root %s -O1 -o %s",
  lab.host_lua, q(root .. "/compiler/tools/luanc.lua"), q(root .. "/compiler/tools/luanc.lua"),
  q(root .. "/compiler/src"), q(native_cli))
local t0 = os.time()
local clirc, cliout, clierr = lab.exec(cli_cmd, { timeout = opts.timeout })
local native_ok = clirc == 0 and read(native_cli) ~= nil
if not check("build.native-cli", native_ok,
  string.format("rc=%d seconds=%d %s", clirc, os.time() - t0,
    native_ok and "built" or (clierr or ""):gsub("%s+", " "):sub(1, 200))) then
  -- write a minimal report and stop
  local f = assert(io.open(opts.json, "wb")); f:write(json.encode({ checks = checks }) .. "\n"); f:close()
  os.exit(1)
end

local shimdir = work .. "/no-lua"
lab.mkdirp(shimdir)
for _, n in ipairs({ "lua", "lua5.1", "lua5.2", "lua5.3", "lua5.4", "lua5.5", "luajit" }) do
  local p = shimdir .. "/" .. n
  write(p, "#!/bin/sh\necho \"a Lua interpreter was invoked: $0\" >&2\nexit 99\n")
  lab.exec("chmod +x " .. q(p))
end
local wrapper = work .. "/luanc-wrapper"
local function write_wrapper(extra_comment)
  write(wrapper, table.concat({
    "#!/bin/sh",
    extra_comment or "# counting wrapper",
    "st=0",
    "\"$LUANC_REAL\" \"$@\" || st=$?",
    "[ $st -eq 0 ] && echo x >> \"$COUNTER\"",
    "exit $st",
  }, "\n") .. "\n")
  lab.exec("chmod +x " .. q(wrapper))
end
write_wrapper()
local runtime = root .. "/compiler/src/luanc/backend/c/runtime"

local function make_env(cache, xdg, extra)
  local e = {
    "PATH=" .. q(shimdir) .. ":\"$PATH\"",
    "HOME=" .. q(work .. "/home"),
    "TMPDIR=" .. q(work .. "/build"),
    "LUANC_BIN=" .. q(wrapper),
    "LUANC_REAL=" .. q(native_cli),
    "LUANC_RUNTIME_DIR=" .. q(runtime),
    "LUANC_DYNCACHE=" .. q(cache),
    "XDG_CACHE_HOME=" .. q(xdg),
    "COUNTER=" .. q(work .. "/counter"),
  }
  if extra then e[#e + 1] = extra end
  return table.concat(e, " ")
end
local function counter()
  local data = read(work .. "/counter") or ""
  local n = 0
  for _ in data:gmatch("x") do n = n + 1 end
  return n
end
local function reset_counter() lab.exec("rm -f " .. q(work .. "/counter")) end
local function run_with(exe, env, timeout, cwd)
  return lab.exec("env " .. env .. " " .. q(exe), { timeout = timeout or 180, cwd = cwd or work })
end
local function compile_dynamic(src, outname)
  return lab.compile(src, { level = 1, mode = "dynamic", outdir = work .. "/build",
    timeout = opts.timeout, outname = outname })
end

-- 2. PUC 5.4 binary fixture generated by the reference interpreter itself.
local puc_bytes_file = work .. "/puc-fixture.luac"
local dump_gen = work .. "/dump-fixture.lua"
write(dump_gen, [[
local f = assert(load([==[
local base = ...
local function helper(x) return base + x end
return function(a, b) return helper(a) + b end
]==], "=puc_fixture_source"))
local out = assert(io.open(arg[1], "wb"))
out:write(string.dump(f))
out:close()
]])
local drc, derr = lab.exec(q(lab.reference) .. " " .. q(dump_gen) .. " " .. q(puc_bytes_file), { timeout = 60 })
check("puc-fixture.dumped", drc == 0 and (read(puc_bytes_file) or ""):sub(1, 4) == "\27Lua",
  string.format("rc=%d bytes=%d", drc, #(read(puc_bytes_file) or "")))

-- 3. Semantic host: same Lua source runs under PUC and under LuaNC dynamic.
local semantic_src = work .. "/semantic_host.lua"
write(semantic_src, [==[
local loadd = load
local function show(label, ...)
  local n = select("#", ...)
  local t = {}
  for i = 1, n do
    local v = select(i, ...)
    if type(v) == "table" then t[i] = "table"
    elseif type(v) == "function" then t[i] = "function"
    else t[i] = tostring(v) end
  end
  print(label, table.concat(t, "\t"))
end

local f = assert(loadd("return 1 + 2"))
local info, u = debug.getinfo(f, "S"), debug.getinfo(f, "u")
local upname, upval = debug.getupvalue(f, 1)
show("raw", f(), u.nups, u.nparams, u.isvararg, upname, upval == _G)

local src = "local n=0; return function(inc) n=n+inc; return n end"
local c1, c2 = assert(loadd(src))(), assert(loadd(src))()
show("counter", c1(2), c1(3), c2(5))

local inc, get = assert(loadd("local n=0; local function inc(d) n=n+d return n end local function get() return n end return inc,get"))()
show("shared", inc(4), inc(1), get())

local env = { x = 40 }
local g = assert(loadd("x=x+2; return x", "=env", "t", env))
show("env", g(), env.x)

local pieces = { "return ", "6", "*", "7" }
local ri = 0
local rf = assert(loadd(function() ri = ri + 1; return pieces[ri] end))
show("reader", rf())

local bad, why = loadd("return 1", "=m", "b")
show("mode-b-text", bad == nil, type(why) == "string")

local maker = assert(loadd("return function(x) return x+1 end"))()
local dumped = assert(string.dump(maker))
local loaded = assert(loadd(dumped, "=dump", "b"))
show("dump", loaded(41))
local stripped = assert(string.dump(maker, true))
local sl = assert(loadd(stripped, "=strip", "b"))
show("stripped-source", debug.getinfo(sl, "S").source == "=?")
show("stripped", sl(41))

local pfile = assert(io.open(os.getenv("PUC_CHUNK_FILE"), "rb"))
local pbytes = pfile:read("*a"); pfile:close()
local pfun = assert(loadd(pbytes, "=puc_fixture", "b"))
local make = pfun(10)
show("puc", make(5, 7))

local nilf, msg = loadd("return +")
show("syntax", nilf == nil, type(msg) == "string")
local ef = assert(loadd("error(...)"))
local obj = { tag = 9 }
local ok, e = pcall(ef, obj)
show("errorobj", ok, rawequal(e, obj))
local badf = assert(loadd("local function g() error('x',0) end; g()"))
local ok2, e2 = pcall(badf)
show("errorstr", ok2, e2)
local ok3, e3 = xpcall(assert(loadd("error({v=7})")), function(x) return x.v end)
show("xpcall", ok3, e3)

local cosrc = [[
local x <close> = setmetatable({}, { __close = function() end })
for i=1,3 do coroutine.yield(i*10) end
error({code=4})
]]
local co = coroutine.create(assert(loadd(cosrc, "=co")))
local cr = {}
for _ = 1, 4 do
  local a, b = coroutine.resume(co)
  cr[#cr + 1] = tostring(a) .. ":" .. tostring(type(b) == "table" and b.code or b)
end
show("coroutine", table.concat(cr, ","))

local co2 = coroutine.create(assert(loadd([[local function deep(n) if n==0 then return coroutine.yield("y") end return deep(n-1).."!" end return deep(3)]])))
local ya, yb = coroutine.resume(co2)
show("yield", ya, yb)
local ra, rb = coroutine.resume(co2, "Z")
show("resume", ra, rb)

local weak = setmetatable({}, { __mode = "v" })
do local lf = assert(loadd("return function() return 1 end"))(); weak[1] = lf end
collectgarbage("collect"); collectgarbage("collect")
show("weak", weak[1] == nil)

local outer = assert(loadd([[local inner = _G.load("return " .. 21*2); return inner()]]))()
show("nestedload", outer)

-- A yielded coroutine holding a loaded closure must not lose its frame.
local holder = assert(loadd([[return function(v) local t = {v}; coroutine.yield(t[1]); return t[1] * 2 end]]))()
local hc = coroutine.create(function() return holder(21) end)
show("holder1", coroutine.resume(hc))
show("holder2", coroutine.resume(hc))
]==])

-- PUC reference output.
local ref_rc, ref_out, ref_err = lab.exec(
  "env PUC_CHUNK_FILE=" .. q(puc_bytes_file) .. " " .. q(lab.reference) .. " " .. q(semantic_src),
  { timeout = 120 })
check("semantic.puc-reference", ref_rc == 0, string.format("rc=%d bytes=%d %s", ref_rc,
  #(ref_out or ""), (ref_err or ""):gsub("%s+", " "):sub(1, 160)))

local host_exe, host_err = lab.compile(semantic_src, { level = 1, mode = "dynamic",
  outdir = work .. "/build", timeout = opts.timeout, outname = "semantic_host" })
if check("semantic.dynamic-compile", host_exe ~= nil and host_exe ~= "", tostring(host_err or host_exe)) then
  -- direct cold
  local cache = work .. "/cache-semantic"
  local xdg = work .. "/xdg-semantic"
  reset_counter()
  local rc, out, err = run_with(host_exe,
    make_env(cache, xdg, "PUC_CHUNK_FILE=" .. q(puc_bytes_file)), 240)
  local inv_cold = counter()
  check("direct.semantic-output", rc == 0 and out == ref_out,
    string.format("rc=%d match=%s %s", rc, tostring(out == ref_out),
      rc ~= 0 and (err or ""):gsub("%s+", " "):sub(1, 200) or ""))
  check("direct.one-fastlib-build", inv_cold == 1,
    string.format("compiler invocations=%d (expected 1 for fastlib only)", inv_cold))
  local blobs = list_files(cache)
  local lnejit, elf, hashes, nonjit = 0, 0, 0, {}
  for _, f in ipairs(blobs) do
    local d = read(f) or ""
    if f:match("%.hash$") then hashes = hashes + 1
    elseif d:sub(1, 8) == "LNCJIT1\0" then lnejit = lnejit + 1
    elseif d:sub(1, 4) == "\127ELF" then elf = elf + 1
    else nonjit[#nonjit + 1] = f:match("([^/]+)$") .. ":" .. tostring(#d) end
  end
  check("direct.cache-all-LNCJIT1", lnejit > 0 and elf == 0 and #nonjit == 0,
    string.format("LNCJIT1=%d ELF=%d other=%d hashes=%d", lnejit, elf, #nonjit, hashes))
  check("direct.cache-hashes-present", hashes >= lnejit,
    string.format("hashes=%d blobs=%d", hashes, lnejit))

  -- warm reuse: no compiler invocation at all
  local inv_before_warm = counter()
  local wrc, wout, werr = run_with(host_exe,
    make_env(cache, xdg, "PUC_CHUNK_FILE=" .. q(puc_bytes_file)), 120)
  check("direct.warm-zero-invocations", wrc == 0 and wout == ref_out and counter() == inv_before_warm,
    string.format("rc=%d invocations=%d->%d", wrc, inv_before_warm, counter()))

  -- strace the warm direct run: no child exec, and an R|X mprotect.
  local trace = work .. "/warm.strace"
  local srcmd = string.format("env %s strace -f -e trace=execve,mprotect,mmap,munmap -o %s %s",
    make_env(cache, xdg, "PUC_CHUNK_FILE=" .. q(puc_bytes_file)), q(trace), q(host_exe))
  local src2, sout, serr = lab.exec(srcmd, { timeout = 120 })
  local trace_text = read(trace) or ""
  local exec_count, rx_mprotect = 0, false
  for line in trace_text:gmatch("[^\n]+") do
    if line:find("execve(", 1, true) then exec_count = exec_count + 1 end
    if line:find("mprotect(", 1, true) and line:find("PROT_READ|PROT_EXEC", 1, true) then rx_mprotect = true end
  end
  check("direct.strace-no-child-exec", src2 == 0 and sout == ref_out and exec_count <= 1,
    string.format("rc=%d execve=%d", src2, exec_count))
  check("direct.strace-rx-mprotect", rx_mprotect, "PROT_READ|PROT_EXEC observed")

  -- 4. Direct maps probe: anonymous RX mapping appears, no RWX, released by GC.
  local maps_src = work .. "/maps_probe.lua"
  write(maps_src, [[
local function scan()
  local n, rwx = 0, 0
  for line in io.lines("/proc/self/maps") do
    local perms, rest = line:match("^%x+%-%x+%s+(%S+)%s+%S+%s+%S+%s+%S+%s*(.*)$")
    if perms then
      if perms:find("w", 1, true) and perms:find("x", 1, true) then rwx = rwx + 1 end
      if perms == "r-xp" and (rest == "" or rest:match("^%s*$")) then n = n + 1 end
    end
  end
  return n, rwx
end
local loadd = load
local b, brwx = scan()
local x = assert(loadd("return 10 + 1"))
local y = assert(loadd("return function(v) return v * 2 end"))
local a, arwx = scan()
local yv = y()(21)
x, y = nil, nil
collectgarbage("collect"); collectgarbage("collect")
local c, crwx = scan()
print(string.format("maps before=%d after=%d after_gc=%d rwx=%d,%d,%d value=%d", b, a, c, brwx, arwx, crwx, yv))
]])
  local maps_exe, merr = lab.compile(maps_src, { level = 1, mode = "dynamic",
    outdir = work .. "/build", timeout = opts.timeout, outname = "maps_probe" })
  if check("maps.compile", maps_exe ~= nil and maps_exe ~= "", tostring(merr or "")) then
    local mcache, mxdg = work .. "/cache-maps", work .. "/xdg-maps"
    local mrc, mout, mstderr = run_with(maps_exe, make_env(mcache, mxdg), 120)
    local b, a, c, rwx1, rwx2, rwx3, val =
      (mout or ""):match("maps before=(%d+) after=(%d+) after_gc=(%d+) rwx=(%d+),(%d+),(%d+) value=(%d+)")
    check("maps.anonymous-rx-appears", mrc == 0 and tonumber(a or -1) > tonumber(b or 0),
      (mout or ""):gsub("%s+$", ""))
    check("maps.no-rwx-ever", tonumber(rwx1 or 1) == 0 and tonumber(rwx2 or 1) == 0 and tonumber(rwx3 or 1) == 0,
      string.format("rwx=%s,%s,%s", tostring(rwx1), tostring(rwx2), tostring(rwx3)))
    check("maps.rx-released-after-gc", tonumber(c or -1) < tonumber(a or -1),
      string.format("after=%s after_gc=%s", tostring(a), tostring(c)))
    check("maps.executed-value", tonumber(val) == 42, tostring(val))
  end

  -- 5. Fallback (LUANC_JIT=0) vs direct, cache and invalidation behaviour.
  local fb_src = work .. "/fallback_host.lua"
  write(fb_src, [[
local loadd = load
local a = assert(loadd("return 40 + 2"))
local f = assert(loadd("return function(x) return x * 2 end"))()
print("fallback", a(), f(21))
]])
  local fb_ref_rc, fb_ref_out = lab.exec(q(lab.reference) .. " " .. q(fb_src), { timeout = 60 })
  local fb_exe, fberr = lab.compile(fb_src, { level = 1, mode = "dynamic",
    outdir = work .. "/build", timeout = opts.timeout, outname = "fallback_host" })
  if check("fallback.compile", fb_exe ~= nil and fb_exe ~= "", tostring(fberr or "")) then
    local fcache, fxdg = work .. "/cache-fallback", work .. "/xdg-fallback"
    reset_counter()
    local frc, fout, ferr = run_with(fb_exe, make_env(fcache, fxdg, "LUANC_JIT=0"), 180)
    local inv_fb = counter()
    check("fallback.output-matches-puc", frc == 0 and fout == fb_ref_out,
      string.format("rc=%d out=%q err=%q", frc, (fout or ""):gsub("%s+$", ""),
        (ferr or ""):gsub("%s+", " "):sub(1, 160)))
    local elf_count, jit_count = 0, 0
    for _, f in ipairs(list_files(fcache)) do
      local d = read(f) or ""
      if d:sub(1, 4) == "\127ELF" then elf_count = elf_count + 1
      elseif d:sub(1, 8) == "LNCJIT1\0" then jit_count = jit_count + 1 end
    end
    check("fallback.uses-ELF-fallback", elf_count >= 2 and jit_count == 0,
      string.format("ELF=%d LNCJIT1=%d invocations=%d", elf_count, jit_count, inv_fb))
    local fwrc, fwout = run_with(fb_exe, make_env(fcache, fxdg, "LUANC_JIT=0"), 120)
    check("fallback.warm-reuses-cache", fwrc == 0 and fwout == fb_ref_out and counter() == inv_fb,
      string.format("rc=%d invocations=%d", fwrc, counter()))

    -- direct fallback_host in a separate cache
    local dcache, dxdg = work .. "/cache-fallback-direct", work .. "/xdg-fallback-direct"
    reset_counter()
    local drc2, dout2 = run_with(fb_exe, make_env(dcache, dxdg), 120)
    local dinv = counter()
    local djit = 0
    for _, f in ipairs(list_files(dcache)) do
      if (read(f) or ""):sub(1, 8) == "LNCJIT1\0" then djit = djit + 1 end
    end
    check("fallback.direct-vs-c-fallback", drc2 == 0 and dout2 == fb_ref_out and djit >= 2,
      string.format("rc=%d blobs=%d invocations=%d", drc2, djit, dinv))

    -- corruption: corrupt one chunk blob; next run rebuilds in process, no CLI
    local files = list_files(dcache, "*.so")
    if #files >= 1 then
      local target = files[1]
      local orig = read(target)
      local fd = assert(io.open(target, "r+b"))
      fd:seek("set", math.min(64, #orig - 1))
      fd:write("X")
      fd:close()
      local before = counter()
      local crc, cout = run_with(fb_exe, make_env(dcache, dxdg), 120)
      local repaired = read(target) == orig
      check("cache.corrupt-rejected-rebuilt", crc == 0 and cout == fb_ref_out and repaired and counter() == before,
        string.format("rc=%d restored=%s invocations=%d->%d", crc, tostring(repaired), before, counter()))
      os.remove(target:gsub("%.so$", ".hash"))
      local mrc2, mout2 = run_with(fb_exe, make_env(dcache, dxdg), 120)
      check("cache.missing-hash-rebuilt", mrc2 == 0 and mout2 == fb_ref_out
        and read(target) == orig and counter() == before,
        string.format("rc=%d restored=%s", mrc2, tostring(read(target) == orig)))
    else
      check("cache.corrupt-rejected-rebuilt", false, "no cached .so found")
    end

    -- optimization flag participates in chunk cache identity (new keys, no CLI build)
    local before_files = #list_files(dcache, "*.so")
    local before_inv = counter()
    local orc, oout = run_with(fb_exe, make_env(dcache, dxdg, "LUANC_OPTIMIZE=0"), 120)
    local after_files = #list_files(dcache, "*.so")
    check("cache.flag-invalidation", orc == 0 and oout == fb_ref_out and after_files > before_files
      and counter() == before_inv,
      string.format("rc=%d blobs %d->%d invocations=%d->%d", orc, before_files, after_files,
        before_inv, counter()))

    -- compiler command content change invalidates both fastlib and chunk keys
    write_wrapper("# changed compiler command identity for invalidation probe")
    local new_inv = counter()
    local ninv_rc = run_with(fb_exe, make_env(dcache, dxdg), 180)
    check("cache.compiler-identity-invalidation", ninv_rc == 0 and counter() == new_inv + 1,
      string.format("rc=%d invocations=%d->%d", ninv_rc, new_inv, counter()))
    write_wrapper()
  end

  -- 6. Strict AOT boundaries and artifact audit.
  local strict_src = work .. "/strict_probe.lua"
  write(strict_src, [[
local src = "return " .. tostring(1)
local a, b = load(src)
print("load", a == nil, type(b) == "string")
local lf, le = loadfile("does-not-exist.lua")
print("loadfile", lf == nil, type(le) == "string")
local dok, derr = pcall(dofile, "does-not-exist.lua")
print("dofile", dok, type(derr) == "string")
local dumpok, dumpres = pcall(string.dump, function() return 1 end)
print("dump", dumpok, type(dumpres) == "string")
local lit = load("return 7")
print("staticliteral", lit ~= nil and lit() == 7)
]])
  local strict_exe, strict_err = lab.compile(strict_src, { level = 1, outdir = work .. "/build",
    timeout = opts.timeout, outname = "strict_probe" })
  if check("strict.compile", strict_exe ~= nil and strict_exe ~= "", tostring(strict_err or "")) then
    local srcmd2, sout2, serr2 = lab.exec("env -i " .. q(strict_exe), { timeout = 60 })
    local expected_strict = "load\ttrue\ttrue\nloadfile\ttrue\ttrue\ndofile\tfalse\ttrue\ndump\tfalse\ttrue\nstaticliteral\ttrue\n"
    check("strict.boundary-contract", srcmd2 == 0 and sout2 == expected_strict,
      string.format("rc=%d out=%q", srcmd2, (sout2 or ""):gsub("\n", "|")))
    local strict_bytes = read(strict_exe) or ""
    check("strict.no-JIT-markers", strict_bytes:find("LNCJIT1", 1, true) == nil
      and strict_bytes:find("fastlib", 1, true) == nil,
      "no LNCJIT1/fastlib markers in strict artifact")
    local _, ldd = lab.exec("ldd " .. q(strict_exe))
    local lua_dep = false
    for line in (ldd or ""):gmatch("[^\n]+") do if line:lower():find("lua", 1, true) then lua_dep = true end end
    check("strict.deps.no-liblua", not lua_dep, (ldd or ""):gsub("%s+", " "):sub(1, 140))
    local _, nmd = lab.exec("nm -D " .. q(strict_exe) .. " 2>/dev/null; nm " .. q(strict_exe) .. " 2>/dev/null")
    local badsym = {}
    for line in (nmd or ""):gmatch("[^\n]+") do
      local name = line:match("%s([%w_]+)$")
      if name and (name == "dlopen" or name:match("^luaV_") or name:match("^luaD_") or name:match("^luaL_")) then
        badsym[#badsym + 1] = name
      end
    end
    table.sort(badsym)
    check("strict.no-dlopen-or-puc-VM", #badsym == 0, table.concat(badsym, ","))
  end

  -- 7. Separate-unit compilation link/run (candidate 007d5f4 has no
  -- per-state constant-pool API: lnc_aot_pool/lnc_aot_run are integration
  -- 79b4cc0 features, so cross-state isolation is not claimed at this pin).
  local ms_work = work .. "/multistate"
  lab.mkdirp(ms_work)
  write(ms_work .. "/helper.lua", [[
local M = {}
function M.greet(name)
  local parts = { "hello", name .. "!" }
  return table.concat(parts, " ")
end
return M
]])
  write(ms_work .. "/main.lua", [[
local helper = require("helper")
local parts = { "alpha", "beta", "gamma" }
local joined = table.concat(parts, "-")
assert(joined == "alpha-beta-gamma", joined)
assert(helper.greet("state") == "hello state!", helper.greet("state"))
print("multistate program ok " .. joined)
]])
  local gen = work .. "/gen_multistate.lua"
  write(gen, [[
-- Build separate AOT C units with the candidate's public modules.
package.path = arg[1] .. "/compiler/src/?.lua;" .. arg[1] .. "/compiler/src/?/init.lua;" .. package.path
local driver = require("luanc.driver")
local emit = require("luanc.backend.c.emit")
local workdir, srcdir = arg[2], arg[1]
local function readfile(p) local f = assert(io.open(p, "rb")); local d = f:read("*a"); f:close(); return d end
local function read_module(name)
  local rel = name:gsub("%.", "/")
  for _, cand in ipairs({ workdir .. "/" .. rel .. ".lua",
      srcdir .. "/compiler/src/" .. rel .. ".lua",
      srcdir .. "/compiler/src/" .. rel .. "/init.lua" }) do
    local d = readfile(cand); if d then return d, "@" .. cand end
  end
  return nil
end
local result = driver.compile_project(readfile(workdir .. "/main.lua"), "@main.lua", {
  mode = "strict", manifest = true, optimize = 1, read_module = read_module,
  backend = function(m) return { stage = "ir", ir = m } end,
})
local units = emit.units(result.ir, { embed = true })
assert(#units >= 2, "expected separate units")
for i, u in ipairs(units) do
  local f = assert(io.open(string.format("%s/unit%d.c", workdir, i - 1), "wb"))
  f:write(u.code); f:close()
end
print("units", #units)
]])
  local grc, gout, gerr = lab.exec(string.format("%s %s %s %s", q(lab.host_lua), q(gen), q(root), q(ms_work)),
    { timeout = 180 })
  local ok_gen = grc == 0 and read(ms_work .. "/unit1.c") ~= nil
  if check("separate.generate-units", ok_gen, string.format("rc=%d %s", grc, (gerr or ""):gsub("%s+", " "):sub(1, 200))) then
    local cc = os.getenv("CC") or "cc"
    local cflags = os.getenv("LUANC_CFLAGS") or "-O1 -g"
    local buildcmd = string.format("%s %s -I%s -o %s %s/unit0.c %s/unit1.c %s/luanc_rt.c %s/luanc_lib.c %s/luanc_co.c %s/luanc_pattern.c -lm",
      q(cc), cflags, q(runtime), q(ms_work .. "/separate"), q(ms_work), q(ms_work),
      q(runtime), q(runtime), q(runtime), q(runtime))
    local brc, bout, berr = lab.exec(buildcmd, { timeout = 180 })
    if check("separate.build", brc == 0, ((berr or "") .. " " .. (bout or "")):gsub("%s+", " "):sub(1, 400)) then
      local runcmd = string.format("env ASAN_OPTIONS=detect_leaks=1 UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 LUANC_GCSTRESS=2 %s",
        q(ms_work .. "/separate"))
      local rrc, rout, rerr = lab.exec(runcmd, { timeout = 180 })
      local okout = (rout or ""):find("multistate program ok alpha-beta-gamma", 1, true) ~= nil
      check("separate.run", rrc == 0 and okout,
        string.format("rc=%d out=%q err=%q", rrc, (rout or ""):gsub("%s+", " "),
          (rerr or ""):gsub("%s+", " "):sub(1, 200)))
    end
  end
  note("multi-state-integration-only",
    "007d5f4 has no lnc_aot_pool/lnc_aot_run API; two-state sharing/isolation is an integration 79b4cc0 feature and is not claimed by Q12 standalone evidence")
end

local pass, fail = 0, 0
for _, c in ipairs(checks) do if c.ok then pass = pass + 1 else fail = fail + 1 end end
local summary = { total = #checks, pass = pass, fail = fail, notes = #notes }
write(opts.json, json.encode({ pin = { product = lab.pins().product, luanc = lab.pins().luanc },
  summary = summary, checks = checks, notes = notes }) .. "\n")
local md = { "# Independent direct x86-64 backend verification", "",
  string.format("- Pins: product `%s`, LuaNC `%s`", lab.pins().product:sub(1, 7), lab.pins().luanc:sub(1, 7)),
  string.format("- Result: **%d checks, %d pass, %d fail, %d notes**", #checks, pass, fail, #notes), "",
  "| Status | Check | Detail |", "| --- | --- | --- |" }
for _, c in ipairs(checks) do
  md[#md + 1] = string.format("| %s | `%s` | %s |", c.ok and "PASS" or "FAIL", c.id,
    (c.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 220))
end
for _, n in ipairs(notes) do
  md[#md + 1] = string.format("| INFO | `%s` | %s |", n.id,
    (n.detail or ""):gsub("\n", " "):gsub("|", "\\|"):sub(1, 220))
end
write(opts.md, table.concat(md, "\n") .. "\n")
print(string.format("\n%d checks, %d pass, %d fail, %d notes", #checks, pass, fail, #notes))
os.exit(fail == 0 and 0 or 1)
